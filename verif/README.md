# verif : リファクタリングの等価性検証

`src/` のモジュール分割版が、分割前の RTL（コミット `03c7c14`、`verif/golden/` に保存）と
**サイクル単位で完全に同じ動作をする**ことを確認するためのスクリプトです。
RTL を変更したら、両方を実行して PASS を確認してください。

| ファイル | 内容 |
|----------|------|
| `golden/`          | 分割前の RTL（`03c7c14` の `src/` そのまま。比較の基準） |
| `regmap.txt`       | 新旧のレジスタ対応表（形式検証で使用） |
| `run_equiv.sh`     | 形式検証（yosys） |
| `tb_lockstep.v`    | 新旧 2 コアを同じ入力で並走させて毎サイクル比較するテストベンチ |
| `run_lockstep.sh`  | ロックステップ・シミュレーション（Icarus Verilog） |

## 1. 形式検証（`run_equiv.sh`）

```sh
./verif/run_equiv.sh
```

必要なもの: yosys 0.33 以降。

1. 新旧の RTL を読み込み、階層をすべて展開します（S-box の `keep_hierarchy` も外します）。
   状態 SRL と鍵 RAM はバイト単位のレジスタに展開します（`memory_map`）。
2. `regmap.txt` で新旧のレジスタを名前で対応付けます。対応の付かないレジスタがあると FAIL します。
3. `equiv_make` で、対応付けたレジスタと出力ポートの全ビットに等価セル（`$equiv`）を置き、
   `equiv_simple` と `equiv_induct` で証明します。
   `equiv_induct` は時間方向の帰納法なので、シミュレーションで通ったパターンだけでなく、
   **到達可能かどうかに関係なくすべての状態**で、次状態と出力が一致することの証明になります。
4. 非同期リセットは両側とも `async2sync` でモデル化しています
   （非同期リセットのタイミング自体は、下のロックステップ・シミュレーションで確認しています）。

成功すると次のように表示されます。

```
registers paired : 74 (golden) = 74 (refactored)
Found 603 $equiv cells in equiv:
  Of those cells 603 are proven and 0 are unproven.
PASS: refactored RTL is equivalent to verif/golden (all $equiv proven by induction)
```

レジスタ構成を変える変更（レジスタの追加・削除、状態エンコードの変更など）をした場合は、
対応が 1 対 1 に付かなくなるのでこのスクリプトでは証明できません。
その場合は `regmap.txt` を更新するか、ポート単位の比較（下のロックステップ）で確認してください。

## 2. ロックステップ・シミュレーション（`run_lockstep.sh`）

```sh
./verif/run_lockstep.sh kat          # NIST CAVP KAT 810 本
./verif/run_lockstep.sh 1000 2026    # 乱数ベクタ 1000 本（+ 既知解 4 本）、seed=2026
```

必要なもの: Icarus Verilog 12 以降（`final` を使うので `-g2012` で実行します）、Python 3。

`sim/tb_aes256_mini.v` をそのまま使って新コアを駆動・判定し、`tb_lockstep.v` が同じ入力で旧コア
（モジュール名を `*_golden` に変えたコピー）を動かします。毎サイクル、出力ポートと
全レジスタ・記憶配列の全バイト（74 個）を比較し、X を含めて 1 ビットでも違えばエラーにします。
既存テストベンチの内容（間欠入力、処理中のゴミ入力、処理中の非同期リセット、最短タイミングでの
次ブロック投入）がそのまま新旧比較の刺激になります。

最後に `PASS: N vectors` と `LOCKSTEP PASS: ...` の両方が出れば成功です。

## 検証の確かさの確認（ミュータント）

検証が空振りしていないことは、わざとバグを入れた RTL で失敗することで確認しています
（いずれも `run_equiv.sh` が unproven で FAIL）。

| 変更箇所 | 入れたバグ | 結果 |
|----------|------------|------|
| datapath | InvMixColumns の係数ビット 1 個 | FAIL（8 bit 未証明） |
| state    | InvShiftRows の折り返し条件 `<` → `<=` | FAIL（8 bit） |
| state    | MixColumns の折り返し条件 `>=` → `>` | FAIL（16 bit） |
| keysched | Rcon のシフト量 | FAIL（8 bit） |
| keysched | 鍵展開の向き（前向き / 後ろ向き） | FAIL（160 bit） |
| ctrl     | KEYPRE 後の round 値 14 → 13 | FAIL（2 bit） |
| ctrl     | `encrypt_r` のリセット値 | FAIL（1 bit） |
| top      | 出力レジスタの入力元 | FAIL（8 bit） |
| state    | SRL を 1 段短くする | FAIL（レジスタ対応なし） |

ロックステップ・シミュレーションでも、係数ビットのバグを入れると最初のベクタで不一致を検出します。
