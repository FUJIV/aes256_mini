# aes256_mini

AMD Spartan UltraScale+（XCSUxxP）向けの、面積を最優先した AES-256 暗号化 / 復号コアです（Verilog-2001）。
性能より面積を優先しています。100 MHz 制約で **194 LUT（うち分散 RAM 8、SRL 8）/ 41 FF**、BRAM と DSP は使いません。
記憶配列には `ram_style = "distributed"` / `srl_style = "srl"` を付けて、BRAM に推論されないようにしています。

* AES-256 の暗号化と復号を 1 コアで行います。`enc1dec0` でブロックごとに切り替えます。
* 8 bit のバイトシリアル構成です。S-box は 1 個だけで、順方向 / 逆方向 / 鍵展開で共有します。
* 状態は SRL に、鍵は分散 RAM に置いています。鍵展開は鍵 RAM の中でその場で行います
  （暗号化は前向き、復号は後ろ向き）。
* 処理時間（最後の入力 beat → 最後の出力バイト）は暗号化 2624 サイクル、復号 5120 サイクルです。

インタフェース、タイミング、サイクル数、注意事項は **[doc/usage.md](doc/usage.md)** にまとめています。

## ディレクトリ構成

| パス | 内容 |
|------|------|
| `src/aes256_mini.v`          | トップモジュール（各ブロックの接続、S-box の時分割、出力レジスタ） |
| `src/aes256_mini_ctrl.v`     | シーケンサ（phase / byte / tap / round カウンタと各ストローブ） |
| `src/aes256_mini_state.v`    | 状態 SRL と読出し位置の計算（(Inv)ShiftRows、MixColumns の列アクセス） |
| `src/aes256_mini_keysched.v` | 鍵 RAM（32 バイト窓）とその場での鍵展開（t 値、Rcon） |
| `src/aes256_mini_datapath.v` | (Inv)MixColumns の積和アキュムレータと AddRoundKey |
| `src/aes256_mini_sbox.v`     | 順方向と逆方向を共用する S-box（GF(2^8) 逆元テーブルを共有） |
| `sim/tb_aes256_mini.v`   | 自己チェック付きテストベンチ |
| `sim/gen_vectors.py`     | テストベクタを作るスクリプト（Python だけで書いた AES-256 参照モデル。KAT と乱数ベクタ） |
| `sim/nist_kat/`          | NIST CAVP の AES-256 ECB KAT（GFSbox / KeySbox / VarKey / VarTxt、未改変の .rsp） |
| `sim/nist_kat2hex.py`    | NIST の .rsp をテストベンチ用ベクタに変換するスクリプト（参照モデルとの照合も行う） |
| `sim/run_xsim.sh`        | Vivado xsim でシミュレーションを実行するスクリプト |
| `verif/`                 | リファクタリングの等価性検証（形式検証とロックステップ・シミュレーション。[verif/README.md](verif/README.md)） |
| `doc/usage.md`           | 使用方法（ポート、プロトコル、サイクル数、リソース） |

## インタフェース概要

```verilog
module aes256_mini (
  input  wire        clk,
  input  wire        reset_n,       // 非同期リセット（Low アクティブ）
  input  wire [15:0] key_in,        // 鍵 2 バイト / beat
  input  wire [7:0]  d_in,          // データ 1 バイト / beat
  input  wire        dk_valid,      // beat 有効
  input  wire        enc1dec0,      // 1: 暗号化, 0: 復号（beat 0 でサンプル）
  output reg  [7:0]  d_out_r,       // 結果 1 バイト
  output reg         d_out_valid_r  // 結果有効（4 サイクルに 1 回 × 16）
);
```

16 beat で鍵 256 bit とデータ 128 bit を入れると、結果の 16 バイトが MSB 側から順に出てきます。

## アーキテクチャ

```mermaid
flowchart LR
  ctrl["u_ctrl<br/>aes256_mini_ctrl<br/>シーケンサ"] -.->|phase / byte / tap / round<br/>ストローブ| blocks((各ブロック))
  din[d_in] --> SRL
  subgraph u_state [u_state : aes256_mini_state]
    SRL["状態 SRL<br/>32 x 8 bit"]
  end
  subgraph u_key [u_key : aes256_mini_keysched]
    KRAM["鍵 RAM<br/>偶数 / 奇数バンク<br/>16 x 8 bit x 2"]
    KT["t レジスタ<br/>(SubWord / Rcon)"]
  end
  kin[key_in] --> KRAM
  SRL -->|state_byte| MUX{{"tap 0/1 : state<br/>tap 2/3 : key"}}
  KRAM -->|key_byte| MUX
  MUX --> SBOX["u_sbox<br/>S-box (順 / 逆 共用)"]
  subgraph u_dp [u_dp : aes256_mini_datapath]
    ACC["MixColumns<br/>Horner 積和<br/>acc 8 bit"]
    XOR(("⊕ ARK"))
  end
  SBOX -->|sbox_out| ACC
  SRL -->|state_byte| ACC
  ACC --> XOR
  KRAM -->|key_byte| XOR
  XOR -->|result| SRL
  XOR --> dout[d_out_r]
  SBOX -->|sbox_out| KT
  KT --> KRAM
```

1 バイトの処理は 4 サイクル（tap 0〜3）で 1 ステップです。MixColumns ではこのステップを係数のビット数
（暗号化 2 回、復号 4 回）繰り返し、「最終ビット」のステップでだけ鍵更新と書き戻しを行います。

| tap | 状態 SRL（読出し） | S-box の入力 | 鍵スケジュール | データパス |
|-----|--------------------|--------------|----------------|------------|
| 0 | 元バイト（MixColumns は列タップ 0） | 状態バイト（SubBytes 用） | − | 加算（最初のステップは acc をクリア、以降は acc を 2 倍してから加算） |
| 1 | MixColumns は列タップ 1 | 状態バイト | − | MixColumns のみ加算 |
| 2 | MixColumns は列タップ 2 | 鍵バイト | 最終ビット: t 値を計算して保持 | MixColumns のみ加算 |
| 3 | MixColumns は列タップ 3 | 鍵バイト | 最終ビット: `slot ^= t` | 最終ビット: AddRoundKey、状態 SRL へ書き戻し |

* **状態 SRL**: 32 段 × 8 bit の可変長シフトレジスタです。pass ごとに新しい 16 バイトを書き込み、
  古い 16 バイトを読みアドレスを変えて読み出します。ShiftRows と MixColumns の列アクセスは
  読みアドレスの計算だけで実現しています。
* **鍵 RAM**: 鍵展開した鍵のうち 32 バイト分を窓として持つ循環バッファです。
  `slot ^= t(kb)` という同じ操作で、前向き展開（rk[r] から rk[r+2] を作る）と
  後ろ向き展開（rk[r+1] から rk[r-1] を戻す）の両方を行います。
  1 beat で鍵 2 バイトを書き込むために、偶数バイトと奇数バイトのバンクに分けています。
* **MixColumns / InvMixColumns**: 1 出力バイトにつき 4 タップ ×（係数のビット数）サイクルをかけて、
  8 bit アキュムレータ 1 個で積和を計算します。
* **S-box**: 逆元テーブルを 1 つだけ持ち、`S(x)=A(inv(x))`、`S⁻¹(x)=inv(A⁻¹(x))` とします。
  S-box は別階層（`keep_hierarchy`）にしています。フラットにすると周りのマルチプレクサが
  テーブルに取り込まれて、かえって約 25 LUT 増えるためです。

## コーディング規約

* インデントは半角スペース 2 個
* 1 つの FF（レジスタ）に always 文を 1 つ
* 制御レジスタは非同期リセット（`reset_n`、Low アクティブ）
* 記憶配列（状態 SRL と鍵 RAM）は、SRL / LUTRAM にマップさせるためにリセットを付けていません
  （毎回のロードで全部上書きします）

## シミュレーション

Vivado 2025.2 の xsim を使います。

```sh
cd sim
./run_xsim.sh kat        # NIST CAVP KAT（AES-256 ECB、暗号化 405 本 + 復号 405 本）
./run_xsim.sh            # 乱数ベクタ 200 本（+ KAT 4 本）、seed=1
./run_xsim.sh 1000 2026  # 乱数ベクタ 1000 本、seed=2026
```

実行前に、環境変数 `VIVADO` に Vivado のインストールディレクトリを設定してください
（例: `export VIVADO=/opt/Xilinx/2025.2/Vivado`）。`VIVADO` が未設定でも、
`xvlog` / `xelab` / `xsim` に PATH が通っていればそれを使います。
最後に `PASS: N vectors` と表示されれば成功です。

### 波形の出力

| オプション | 内容 |
|------------|------|
| `-w`   | 全信号を `sim/work/tb_aes256_mini.wdb`（Vivado の波形データベース）に記録 |
| `-v`   | 全信号を `sim/work/tb_aes256_mini.vcd`（VCD）に記録 |
| `-n N` | 先頭の N ベクタだけ実行する（`-w` / `-v` を付けたときの既定値は 8） |

```sh
./run_xsim.sh -w kat          # NIST KAT の先頭 8 ベクタの波形（WDB）
./run_xsim.sh -w -v -n 2 kat  # 先頭 2 ベクタの波形を WDB と VCD の両方で出力
xsim --gui work/tb_aes256_mini.wdb   # 波形を開く（Vivado GUI の Open Waveform Database でも可）
gtkwave work/tb_aes256_mini.vcd      # VCD を GTKWave で開く
```

* 1 ベクタあたり約 1 MB（WDB / VCD とも）です。全 810 ベクタを記録すると 1 GB 近くになるので、
  `-n` で絞ってください。
* VCD の仕様では配列を記録できません。そこで、状態 SRL と鍵 RAM の中身はテストベンチの
  `wv_state[255:0]`（`[8n+:8]` = SRL 位置 n、0 が最新）と `wv_key[255:0]`（`[8s+:8]` = 鍵スロット s）
  として見られるようにしています。

テストベンチで確認していること:

* NIST CAVP の KAT（`KAT_AES.zip` の ECBGFSbox256 / ECBKeySbox256 / ECBVarKey256 / ECBVarTxt256、計 810 本）
* FIPS-197 C.3 / SP800-38A F.1.5 の既知解（暗号化と復号）と、乱数ベクタ（暗号化と復号を混在）
* beat を連続で入れる場合と、間を空けて入れる場合
* 処理中の `dk_valid`、データ、`enc1dec0` のゴミ入力を無視すること
* `enc1dec0` を beat 0 でだけサンプルすること
* 16 バイト目の出力と同じサイクルに次のブロックを入れられること（最短の投入タイミング）
* 処理中に非同期リセットを入れたとき、そのブロックが破棄されて何も出力しないこと

## Lint

```sh
verilator --lint-only -Wall --top-module aes256_mini src/*.v
```

警告なしで通ります（Verilator 5.032）。

## ライセンス

[BEER-WARE LICENSE (Revision 42)](LICENSE)
