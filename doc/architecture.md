# aes256_mini アーキテクチャ

RTL（`src/`）のブロック構成と、データ・制御の流れをまとめた資料です。
図中の名前は RTL のインスタンス名・信号名そのままです。

## 1. データフロー

1 バイトの処理（4 サイクル = tap 0〜3）で、データがどのブロックを通るかを示します。
太線は状態への書き戻し、点線は鍵の更新（その場での鍵展開）です。

| インスタンス | モジュール | 役割 |
|--------------|------------|------|
| `u_ctrl`  | `aes256_mini_ctrl`     | シーケンサ（下の「2. 制御信号」） |
| `u_state` | `aes256_mini_state`    | 状態シフトレジスタと読出し位置 |
| `u_key`   | `aes256_mini_keysched` | 鍵 RAM と鍵展開 |
| `u_sbox`  | `aes256_mini_sbox`     | S-box（順 / 逆 共用） |
| `u_dp`    | `aes256_mini_datapath` | (Inv)MixColumns 積和と AddRoundKey |
| （トップ） | `aes256_mini`         | `state_in`・`sbox_in` の mux、出力レジスタ |

```mermaid
flowchart LR
  din(["d_in"])
  kin(["key_in"])
  SIN[/"state_in<br/>LOAD: d_in<br/>他: result"\]

  subgraph u_state["u_state"]
    SRL["srl<br/>32 x 8 bit<br/>シフトレジスタ<br/>（rd_pos で読出し）"]
  end

  subgraph u_key["u_key"]
    RAM["ram_even / ram_odd<br/>32 バイトの鍵窓"]
    T["t_r<br/>SubWord / Rcon"]
  end

  SBX[/"sbox_in<br/>tap 0/1: state_byte<br/>tap 2/3: key_byte"\]

  subgraph u_sbox["u_sbox"]
    SB["S-box<br/>順 / 逆 共用"]
  end

  subgraph u_dp["u_dp"]
    OPD[/"operand<br/>SUBSHIFT: sbox_out<br/>他: state_byte"\]
    ACC["acc_r<br/>MixColumns 積和"]
    ARK(("⊕<br/>ARK"))
  end

  OUT["d_out_r"]

  din --> SIN
  SIN -->|"shift_in"| SRL
  kin --> RAM
  SRL -->|"state_byte"| SBX
  RAM -->|"key_byte"| SBX
  SBX --> SB
  SB -->|"sbox_out"| OPD
  SRL -->|"state_byte"| OPD
  OPD --> ACC
  ACC -->|"acc_next"| ARK
  RAM -->|"key_byte"| ARK
  SB -.->|"sbox_out（tap 2）"| T
  RAM -.-|"tap 3: slot ^= t"| T
  ARK ==>|"result（tap 3）"| SIN
  SIN -->|"out_byte"| OUT
```

- **S-box は 1 個を時分割**で使います。tap 0/1 は状態バイト（SubBytes）、tap 2/3 は鍵バイト（鍵展開の t 値）です。
- **状態はシフトレジスタ 1 本**です。1 パスで新しい 16 バイトを先頭に入れる間、古い 16 バイトはまだ後ろに残っているので、別のバッファは要りません。ShiftRows は読出し位置（`rd_pos`）を変えるだけで実現しています。
- **鍵 RAM は 32 バイトの窓**で、ラウンド鍵 2 個分を保持します。1 バイトごとに `slot ^= t` で、その場で次の鍵に更新します（暗号化は前向き、復号は後ろ向き）。
- **出力** `d_out_r` は状態の書込みデータ（`state_in`）を共有し、最終ラウンドの書き戻しバイトを取り込みます。

## 2. 制御信号

`u_ctrl` がすべてのカウンタを持ち、各ブロックへ位置情報とストローブを配ります。

```mermaid
flowchart LR
  subgraph u_ctrl["u_ctrl : aes256_mini_ctrl"]
    direction TB
    CNT["カウンタ<br/>phase_r / byte_r / tap_r<br/>bitcnt_r / round_r / encrypt_r"]
    DEC["デコード"]
    CNT --> DEC
  end

  in(["dk_valid / enc1dec0"]) --> CNT

  DEC -->|"byte_idx / tap<br/>ph_subshift / ph_mixcol / encrypt"| ST["u_state"]
  DEC -->|"state_shift =<br/>load_beat or (state_busy and byte_done)"| ST
  DEC -->|"byte_idx / tap / round<br/>ph_load / ph_mixcol / encrypt"| KS["u_key"]
  DEC -->|"load_beat<br/>t_capture = key_t_cycle and key_update_en<br/>slot_write = byte_done and key_update_en"| KS
  DEC -->|"tap / mc_bit / acc_clear<br/>ph_subshift / ph_mixcol / encrypt<br/>acc_en = state_busy / ark_en"| DP["u_dp"]
  DEC -->|"sbox_inv = not encrypt and ph_subshift"| SB["u_sbox"]
  DEC -->|"out_byte"| OUT["d_out_r / d_out_valid_r"]
```

| 信号 | 意味 |
|------|------|
| `load_beat` | LOAD 中に `dk_valid` で 1 beat を受け付けたサイクル |
| `acc_clear` | バイト処理の最初のサイクル（アキュムレータをクリア） |
| `key_t_cycle` | 最終係数ビットの tap 2（鍵の t 値を取り込む） |
| `byte_done` | 最終係数ビットの tap 3（書き戻し、鍵スロット更新） |
| `state_busy` | INIT / SUBSHIFT / MIXCOL（アキュムレータが動く） |
| `ark_en` | 書き戻しバイトに AddRoundKey をかける |
| `key_update_en` | このパスで鍵スロットを更新する |
| `out_byte` | 書き戻しバイトが結果バイトでもある（最終 SUBSHIFT パス） |

## 3. フェーズ遷移

1 フェーズ = 16 バイトの 1 パスです（LOAD は 16 beat）。

```mermaid
stateDiagram-v2
  direction LR
  [*] --> LOAD
  LOAD --> INIT : 16 beat 受信（暗号化）
  LOAD --> KEYPRE : 16 beat 受信（復号）
  KEYPRE --> KEYPRE : round 0〜11
  KEYPRE --> INIT : round 12 の終了<br/>（round ← 14）
  INIT --> SUBSHIFT
  SUBSHIFT --> MIXCOL : 最終ラウンド以外
  MIXCOL --> SUBSHIFT
  SUBSHIFT --> LOAD : 最終ラウンド<br/>（結果を出力）
```

| フェーズ | 処理 | 鍵 | 1 バイトのサイクル数 |
|----------|------|----|----------------------|
| LOAD     | 鍵 2 バイトとデータ 1 バイトを受信 | 書込み | 1 beat |
| KEYPRE   | 復号のみ。鍵を前向きに 13 回展開して rk[13], rk[14] を作る | 前向き更新 | 4 |
| INIT     | 最初の AddRoundKey | 暗号化: 前向き更新 | 4 |
| SUBSHIFT | (Inv)SubBytes + (Inv)ShiftRows。復号と最終ラウンドは AddRoundKey も | − | 4 |
| MIXCOL   | (Inv)MixColumns。暗号化は AddRoundKey も | 暗号化: 前向き / 復号: 後ろ向き更新 | 8（暗号化）/ 16（復号） |

## 4. 1 バイトの処理（tap 0〜3）

MIXCOL では 4 サイクルのステップを係数のビット数（暗号化 2 回、復号 4 回）だけ繰り返し、
「最終ビット」のステップでだけ鍵更新と書き戻しを行います。

| tap | 状態 SRL（読出し） | S-box の入力 | 鍵スケジュール | データパス |
|-----|--------------------|--------------|----------------|------------|
| 0 | 元バイト（MIXCOL は列タップ 0） | 状態バイト（SubBytes 用） | − | 加算（最初のステップは acc をクリア、以降は acc を 2 倍してから加算） |
| 1 | MIXCOL は列タップ 1 | 状態バイト | − | MIXCOL のみ加算 |
| 2 | MIXCOL は列タップ 2 | 鍵バイト | 最終ビット: t 値を計算して保持 | MIXCOL のみ加算 |
| 3 | MIXCOL は列タップ 3 | 鍵バイト | 最終ビット: `slot ^= t` | 最終ビット: AddRoundKey、状態 SRL へ書き戻し |

読出し位置の計算式は `src/aes256_mini_state.v`、鍵スロットと t 値の式は `src/aes256_mini_keysched.v`、
MixColumns の係数ビット表は `src/aes256_mini_datapath.v` の先頭コメントにあります。

## 5. 処理フェーズごとの波形

各フェーズで、どの値がどこへセレクトされるかを WaveDrom で示します。
**図の値はすべて RTL シミュレーションの実測値**です（FIPS-197 C.3: 鍵 `000102…1f`、平文 `00112233…ff`）。
図を作るときに、各パスの書き戻し 16 バイトが参照 AES の途中状態と一致することも確認しています。

読み方:

* 値のレーンは、**そのサイクルで実際に使われる値だけ**を色付きで表示し、使われない値は斜線（x）にしています。
  色は出どころを表します（黄: 状態 SRL、橙: S-box、青: 鍵 RAM、緑: データパス）。
* `… ←` のレーンは mux の選択先です（例: `sbox_in ←` が `state_byte` なら、S-box に状態バイトが入っている）。
* `acc_next = f(a, x)` は積和の式です。`a` はアキュムレータ（`acc_r`）、`x` は `operand`、
  `2a` は GF(2^8) の 2 倍（xtime）、`⊕x` はそのサイクルで `x` を加算することを表します。
* `rd_slot` の `src n` は t 値の元になる鍵バイト（tap 2）、`slot n` は更新するスロット（tap 3）です。

### 5.1 LOAD

![LOAD](wave/01_load.svg)

* beat n で `key_in = {K[2n], K[2n+1]}` を `ram_even[n]` / `ram_odd[n]` に、`d_in = D[n]` を状態 SRL に書き込みます。
* 16 beat 目の次のサイクルから、暗号化は INIT、復号は KEYPRE に進みます。

### 5.2 INIT（暗号化）

![INIT](wave/02_init_enc.svg)

* `x = state_byte`（`rd_pos = 15` は書き込みと同じ位置のバイト）を tap 0 で取り込み、tap 3 で `⊕ key_byte`（rk[0]）して書き戻します。
* 同じパスで鍵を前向きに展開します。tap 2 で `src` のバイトから t を作り（byte 0 は RotWord + SubWord + Rcon、
  byte 1 は SubWord）、tap 3 で `slot ^= t` します。AddRoundKey が使うのは**更新前**の `slot` の値です。

### 5.3 SUBSHIFT（暗号化、途中ラウンド）

![SUBSHIFT encrypt](wave/03_subshift_enc.svg)

* `rd_pos` が ShiftRows です。byte 1 は元の byte 5 を読みます。
* tap 0 で `sbox_in ← state_byte`、`x ← sbox_out` です。途中ラウンドは AddRoundKey も鍵更新もありません（`ark_en = 0`）。
* tap 2/3 は S-box も鍵も使いません。

### 5.4 MIXCOL（暗号化）

![MIXCOL encrypt](wave/04_mixcol_enc.svg)

* 係数 {2, 3, 1, 1} を、ビット 1 → 0 の順に 4 タップずつ積和します（Horner 法）。
  `rd_pos` は 15, 14, 13, 12（同じ列の 4 バイト）を順に読みます。
* ビット 1 の係数は {1, 1, 0, 0} なので tap 0, 1 だけ加算し、ビット 0 の係数は {0, 1, 1, 1} なので tap 0 は 2 倍だけ（加算なし）です。
* 最終ビットの tap 2 で鍵の t を作り、tap 3 で AddRoundKey と書き戻し、鍵スロットの更新を同時に行います。

### 5.5 SUBSHIFT（暗号化、最終ラウンド）と出力

![SUBSHIFT encrypt last](wave/05_subshift_enc_last.svg)

* 最終ラウンドだけ AddRoundKey があります（`ark_en = 1`）。
* 書き戻しと同じサイクルに `out_byte` が立ち、次のサイクルで `d_out_valid_r` と暗号文のバイト（`8e`, `a2`, …）が出ます。

### 5.6 KEYPRE（復号のみ）

![KEYPRE](wave/06_keypre_dec.svg)

* 状態とデータパスは止まっていて、鍵の前向き展開だけを行います（13 パスで rk[13], rk[14] を作る）。
* S-box は tap 2 の鍵用（順方向、`sbox_inv = 0`）にだけ使います。

### 5.7 SUBSHIFT（復号）

![SUBSHIFT decrypt](wave/07_subshift_dec.svg)

* `rd_pos` が InvShiftRows です。byte 1 は元の byte 13 を読みます。`sbox_inv = 1` で逆 S-box です。
* 復号は毎ラウンド、このパスで AddRoundKey します（暗号化とは位置が違う）。鍵更新はありません。

### 5.8 MIXCOL（復号）

![MIXCOL decrypt](wave/08_mixcol_dec.svg)

* 係数 {14, 11, 13, 9} を、ビット 3 → 0 の 4 回 × 4 タップで積和します。
  ビットごとの係数は {1,1,1,1}、{1,0,1,0}、{1,1,0,0}、{0,1,1,1} です。
* AddRoundKey はありません（`ark_en = 0`）。
* 鍵は後ろ向きに展開します。`slot` がビット反転し、t は `src` のバイトそのもの（このバイトは SubWord なし）です。

### 波形の再生成

```sh
npm install -g wavedrom-cli   # SVG の描画に使用
python3 doc/wave/gen_waves.py
```

`doc/wave/tb_wave.v` で FIPS-197 C.3 の暗号化と復号をシミュレーション（Icarus Verilog）し、各サイクルの
内部信号から `doc/wave/*.json`（WaveDrom のソース）と `doc/wave/*.svg` を作ります。
参照 AES と一致しない場合はエラーで止まります。RTL を変えたら再生成してください。
