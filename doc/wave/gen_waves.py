#!/usr/bin/env python3
"""WaveDrom diagrams of aes256_mini, generated from RTL simulation.

    python3 doc/wave/gen_waves.py          (needs iverilog; wavedrom-cli for SVG)

1. Simulates FIPS-197 C.3 (encrypt, then decrypt) with doc/wave/tb_wave.v and
   reads the per-cycle trace of the internal select / data signals.
2. Checks the trace against a reference AES-256: the 16 write-back bytes of
   every INIT / SUBSHIFT / MIXCOL pass must equal the reference intermediate
   state, so the diagrams show real, verified values.
3. Cuts one window per processing phase and writes <name>.json (WaveDrom
   source) and <name>.svg (rendered with wavedrom-cli, if found).

Value lanes show "x" (hatched) in the cycles where the value is not used,
so the coloured values are exactly the ones selected in that cycle.
"""
import csv
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
WORK = os.path.join(HERE, "work")

PH_NAME = {0: "LOAD", 1: "KEYPRE", 2: "INIT", 3: "SUBSHIFT", 4: "MIXCOL"}
PH_LOAD, PH_KEYPRE, PH_INIT, PH_SUBSHIFT, PH_MIXCOL = range(5)

# WaveDrom colours for data lanes
C_STATE, C_SBOX, C_KEY, C_DP, C_CTRL = "3", "4", "5", "7", "2"


# ---------------------------------------------------------------------------
# Reference AES-256
# ---------------------------------------------------------------------------
def xt(a):
    a <<= 1
    return (a ^ 0x11B) & 0xFF if a & 0x100 else a


def gmul(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a = xt(a)
        b >>= 1
    return r


def _sbox():
    inv = [0] * 256
    for a in range(1, 256):
        for x in range(1, 256):
            if gmul(a, x) == 1:
                inv[a] = x
                break
    rot = lambda v, k: ((v << k) | (v >> (8 - k))) & 0xFF
    s = [b ^ rot(b, 1) ^ rot(b, 2) ^ rot(b, 3) ^ rot(b, 4) ^ 0x63 for b in inv]
    si = [0] * 256
    for i, v in enumerate(s):
        si[v] = i
    return s, si


SBOX, ISBOX = _sbox()


def expand(key):
    w = [list(key[4 * i:4 * i + 4]) for i in range(8)]
    rcon = 1
    for i in range(8, 60):
        t = list(w[i - 1])
        if i % 8 == 0:
            t = [SBOX[b] for b in t[1:] + t[:1]]
            t[0] ^= rcon
            rcon = xt(rcon)
        elif i % 8 == 4:
            t = [SBOX[b] for b in t]
        w.append([a ^ b for a, b in zip(w[i - 8], t)])
    return [sum(w[4 * r:4 * r + 4], []) for r in range(15)]


def shift_rows(s, inv=False):
    d = -1 if inv else 1
    return [s[4 * ((c + d * r) % 4) + r] for c in range(4) for r in range(4)]


def mix(s, m):
    """(Inv)MixColumns with circulant coefficients m (row 0 = m[0..3])."""
    out = []
    for c in range(4):
        a = s[4 * c:4 * c + 4]
        for r in range(4):
            v = 0
            for k in range(4):
                v ^= gmul(a[k], m[(k - r) % 4])
            out.append(v)
    return out


def xor(a, b):
    return [x ^ y for x, y in zip(a, b)]


def ref_passes(key, pt):
    """Write-back bytes of every INIT / SUBSHIFT / MIXCOL pass (encrypt, decrypt)."""
    rk = expand(key)
    enc = []
    s = xor(pt, rk[0])
    enc.append(s)
    for r in range(1, 15):
        s = shift_rows([SBOX[b] for b in s])
        if r == 14:
            s = xor(s, rk[14])
            enc.append(s)
        else:
            enc.append(s)
            s = xor(mix(s, [2, 3, 1, 1]), rk[r])
            enc.append(s)
    ct = s
    dec = []
    s = xor(ct, rk[14])
    dec.append(s)
    for r in range(13, -1, -1):
        s = xor([ISBOX[b] for b in shift_rows(s, inv=True)], rk[r])
        dec.append(s)
        if r > 0:
            s = mix(s, [14, 11, 13, 9])
            dec.append(s)
    return enc, dec, ct, s


# ---------------------------------------------------------------------------
# Simulation
# ---------------------------------------------------------------------------
def simulate():
    os.makedirs(WORK, exist_ok=True)
    src = [os.path.join(ROOT, "src", f) for f in (
        "aes256_mini_sbox.v", "aes256_mini_ctrl.v", "aes256_mini_state.v",
        "aes256_mini_keysched.v", "aes256_mini_datapath.v", "aes256_mini.v")]
    subprocess.run(["iverilog", "-g2005", "-s", "tb_wave", "-o", "tb_wave.vvp"] + src +
                   [os.path.join(HERE, "tb_wave.v")], cwd=WORK, check=True)
    out = subprocess.run(["vvp", "-n", "tb_wave.vvp"], cwd=WORK, check=True,
                         capture_output=True, text=True).stdout
    if "TRACE OK" not in out:
        sys.exit("simulation result is wrong:\n" + out)
    rows = []
    with open(os.path.join(WORK, "trace.csv")) as f:
        for r in csv.DictReader(f):
            rows.append({k: (None if v in ("x", "z") or "x" in v else int(v)) for k, v in r.items()})
    return rows


def check_against_reference(rows):
    key = bytes(range(32))
    pt = list(bytes.fromhex("00112233445566778899aabbccddeeff"))
    enc_ref, dec_ref, ct, back = ref_passes(key, pt)
    assert bytes(ct).hex() == "8ea2b7ca516745bfeafc49904b496089" and back == pt
    passes = {1: [], 0: []}
    cur = None
    for r in rows:
        if r["state_shift"] and r["phase"] in (PH_INIT, PH_SUBSHIFT, PH_MIXCOL):
            if r["byte"] == 0:
                cur = []
                passes[r["encrypt"]].append(cur)
            cur.append(r["result"])
    assert passes[1] == enc_ref, "encrypt passes differ from reference"
    assert passes[0] == dec_ref, "decrypt passes differ from reference"
    return len(enc_ref), len(dec_ref)


# ---------------------------------------------------------------------------
# WaveDrom
# ---------------------------------------------------------------------------
def h2(v):
    return "--" if v is None else f"{v:02x}"


def bit_lane(name, vals):
    wave, prev = "", None
    for v in vals:
        if v == "|":
            wave += "|"
            continue
        c = "x" if v is None else str(v)
        wave += "." if c == prev else c
        prev = c
    return {"name": name, "wave": wave}


def data_lane(name, vals, color, fmt=h2):
    """vals: list of value or None (= not used) or '|' (gap)."""
    wave, data, prev = "", [], object()
    for v in vals:
        if v == "|":
            wave += "|"
            prev = object()
            continue
        if v is None:
            wave += "." if prev is None else "x"
            prev = None
            continue
        s = fmt(v) if not isinstance(v, str) else v
        if s == prev:
            wave += "."
        else:
            wave += color
            data.append(s)
        prev = s
    return {"name": name, "wave": wave, "data": data}


def lanes_core(rows, show_out=False):
    """Lane groups for INIT / KEYPRE / SUBSHIFT / MIXCOL windows."""
    G = lambda k: [r if r == "|" else r[k] for r in rows]

    def when(k, cond):
        return [r if r == "|" else (r[k] if cond(r) else None) for r in rows]

    busy = lambda r: r["phase"] in (PH_INIT, PH_SUBSHIFT, PH_MIXCOL)
    sub = lambda r: r["phase"] == PH_SUBSHIFT
    data_sbox = lambda r: sub(r) and r["add_en"] == 1           # SubBytes byte enters acc
    key_sbox = lambda r: r["t_capture"] == 1 and r["sub_word"] == 1
    use_state = lambda r: busy(r) and r["add_en"] == 1 and not sub(r) or data_sbox(r)
    use_key = lambda r: r["t_capture"] == 1 or r["slot_write"] == 1 or \
        (r["state_shift"] == 1 and r["ark_en"] == 1)
    use_sbox = lambda r: data_sbox(r) or key_sbox(r)

    def sel(r, f):
        return "|" if r == "|" else f(r)

    ctrl = ["ctrl",
            data_lane("phase", [sel(r, lambda r: PH_NAME[r["phase"]]) for r in rows], C_CTRL),
            data_lane("round", [sel(r, lambda r: str(r["round"])) for r in rows], C_CTRL),
            data_lane("byte_idx", [sel(r, lambda r: str(r["byte"])) for r in rows], C_CTRL),
            data_lane("tap", [sel(r, lambda r: str(r["tap"])) for r in rows], C_CTRL),
            data_lane("mc_bit", [sel(r, lambda r: str(3 - r["bitcnt"]) if r["phase"] == PH_MIXCOL
                                     else None) for r in rows], C_CTRL)]
    state = ["u_state",
             data_lane("rd_pos", [sel(r, lambda r: str(r["rd_pos"]) if use_state(r) else None)
                                  for r in rows], C_STATE),
             data_lane("state_byte", when("state_byte", use_state), C_STATE)]
    sbox = ["u_sbox",
            data_lane("sbox_in ←", [sel(r, lambda r: ("key_byte" if r["tap"] >= 2 else "state_byte")
                                       if use_sbox(r) else None) for r in rows], C_SBOX),
            data_lane("sbox_in", when("sbox_in", use_sbox), C_SBOX),
            bit_lane("sbox_inv", [sel(r, lambda r: r["sbox_inv"] if use_sbox(r) else None) for r in rows]),
            data_lane("sbox_out", when("sbox_out", use_sbox), C_SBOX)]
    key = ["u_key",
           data_lane("rd_slot", [sel(r, lambda r: (("src " if r["tap"] == 2 else "slot ") + str(r["rd_slot"]))
                                     if use_key(r) else None) for r in rows], C_KEY),
           data_lane("key_byte", when("key_byte", use_key), C_KEY),
           data_lane("t ←", [sel(r, lambda r: (("S(key)" if r["sub_word"] else "key") +
                                               (f"^{r['rcon']:02x}" if r["rcon"] else ""))
                                 if r["t_capture"] else None) for r in rows], C_KEY),
           bit_lane("t_capture", G("t_capture")),
           data_lane("t_r", when("t_r", lambda r: r["slot_write"] == 1), C_KEY),
           bit_lane("slot_write", G("slot_write"))]

    def acc_expr(r):
        if not busy(r):
            return None
        base = "0" if r["acc_clear"] else ("2a" if r["tap"] == 0 else "a")
        return base + ("⊕x" if r["add_en"] else "")

    dp = ["u_dp",
          data_lane("x = operand ←", [sel(r, lambda r: ("sbox_out" if sub(r) else "state_byte")
                                     if busy(r) and r["add_en"] else None) for r in rows], C_DP),
          data_lane("x", when("operand", lambda r: busy(r) and r["add_en"] == 1), C_DP),
          bit_lane("add_en", [sel(r, lambda r: r["add_en"] if busy(r) else None) for r in rows]),
          data_lane("acc_next = f(a, x)", [sel(r, acc_expr) for r in rows], C_DP),
          data_lane("acc_next", when("acc_next", busy), C_DP),
          bit_lane("ark_en", [sel(r, lambda r: r["ark_en"] if r["state_shift"] else None) for r in rows]),
          data_lane("result", when("result", lambda r: r["state_shift"] == 1), C_DP)]
    wb = ["write",
          bit_lane("byte_done", G("byte_done")),
          bit_lane("state_shift", G("state_shift"))]
    if show_out:
        wb += [bit_lane("out_byte", G("out_byte")),
               bit_lane("d_out_valid_r", G("d_out_valid_r")),
               data_lane("d_out_r", when("d_out_r", lambda r: r["d_out_valid_r"] == 1), C_DP)]
    return [ctrl, state, sbox, key, dp, wb]


def lanes_load(rows):
    G = lambda k: [r if r == "|" else r[k] for r in rows]
    beat = lambda r: r["load_beat"] == 1

    def when(k, cond):
        return [r if r == "|" else (r[k] if cond(r) else None) for r in rows]

    return [
        ["input",
         bit_lane("dk_valid", G("dk_valid")),
         data_lane("d_in", when("d_in", beat), C_STATE),
         data_lane("key_in", when("key_in", beat), C_KEY, fmt=lambda v: f"{v:04x}")],
        ["ctrl",
         data_lane("phase", [r if r == "|" else PH_NAME[r["phase"]] for r in rows], C_CTRL),
         data_lane("byte_idx", [r if r == "|" else str(r["byte"]) for r in rows], C_CTRL),
         bit_lane("load_beat", G("load_beat"))],
        ["u_state",
         data_lane("state_in ←", [r if r == "|" else ("d_in" if beat(r) else None) for r in rows], C_STATE),
         bit_lane("state_shift", G("state_shift"))],
        ["u_key",
         data_lane("ram_even[byte_idx] ←", [r if r == "|" else
                                            (f"{r['key_in'] >> 8:02x}" if beat(r) else None) for r in rows], C_KEY),
         data_lane("ram_odd[byte_idx] ←", [r if r == "|" else
                                           (f"{r['key_in'] & 0xff:02x}" if beat(r) else None) for r in rows], C_KEY)],
    ]


def window(rows, start, n):
    return rows[start:start + n]


def find(rows, **cond):
    for i, r in enumerate(rows):
        if all(r[k] == v for k, v in cond.items()):
            return i
    raise KeyError(cond)


def find_step(rows, phase, encrypt, rnd, byte):
    """first cycle (tap 0 of the first coefficient bit) of a byte step"""
    for i, r in enumerate(rows):
        if (r["phase"] == phase and r["encrypt"] == encrypt and r["round"] == rnd and
                r["byte"] == byte and r["tap"] == 0 and r["acc_clear"] == 1):
            return i
    raise KeyError((phase, encrypt, rnd, byte))


def emit(name, title, groups, ncyc):
    doc = {"signal": [{"name": "clk", "wave": "p" + "." * (ncyc - 1)}] + groups,
           "head": {"text": title},
           "config": {"hscale": 2}}
    path = os.path.join(HERE, name + ".json")
    with open(path, "w") as f:
        json.dump(doc, f, ensure_ascii=False, indent=1)
    return path


def main():
    rows = simulate()
    ne, nd = check_against_reference(rows)
    print(f"reference check: {ne} encrypt passes and {nd} decrypt passes x 16 bytes match")

    windows = []
    # 1. LOAD (encrypt block): beats 0..3, gap, beats 14..15 and the first INIT cycle
    b0 = find(rows, load_beat=1, byte=0, encrypt=1)
    b14 = find(rows, load_beat=1, byte=14, encrypt=1)
    load_rows = rows[b0 - 1:b0 + 4] + ["|"] + rows[b14:b14 + 3]
    windows.append(("01_load", "LOAD : 1 beat ごとに鍵 2 バイトとデータ 1 バイトを書き込む",
                    lanes_load(load_rows), load_rows))

    def core(name, title, phase, enc, rnd, nbytes=1, extra=0, show_out=False):
        i = find_step(rows, phase, enc, rnd, 0)
        j = find_step(rows, phase, enc, rnd, nbytes) if nbytes < 16 else None
        n = (j - i) if j is not None else 4 * nbytes
        w = window(rows, i, n + extra)
        windows.append((name, title, lanes_core(w, show_out), w))

    # one window per processing phase: (file, title, phase, encrypt, round, bytes shown)
    core("02_init_enc", "INIT（暗号化）: 状態 ⊕ rk[0]、同時に鍵を前向き展開（rk[0] → rk[2]）",
         PH_INIT, 1, 0, nbytes=2)
    core("03_subshift_enc", "SUBSHIFT（暗号化 round 1）: SubBytes + ShiftRows",
         PH_SUBSHIFT, 1, 1, nbytes=2)
    core("04_mixcol_enc", "MIXCOL（暗号化 round 1）: MixColumns {2,3,1,1} + AddRoundKey + 鍵の前向き展開",
         PH_MIXCOL, 1, 1, nbytes=1)
    core("05_subshift_enc_last", "SUBSHIFT（暗号化 round 14 = 最終）: SubBytes + ShiftRows + AddRoundKey → 出力",
         PH_SUBSHIFT, 1, 14, nbytes=2, extra=1, show_out=True)
    core("06_keypre_dec", "KEYPRE（復号のみ）: 鍵の前向き展開だけを行う（状態は動かない）",
         PH_KEYPRE, 0, 0, nbytes=2)
    core("07_subshift_dec", "SUBSHIFT（復号 round 13）: InvShiftRows + InvSubBytes + AddRoundKey",
         PH_SUBSHIFT, 0, 13, nbytes=2)
    core("08_mixcol_dec", "MIXCOL（復号 round 13）: InvMixColumns {14,11,13,9} + 鍵の後ろ向き展開",
         PH_MIXCOL, 0, 13, nbytes=1)

    cli = shutil.which("wavedrom-cli")
    for name, title, groups, w in windows:
        p = emit(name, title, groups, len(w))
        if cli:
            subprocess.run([cli, "-i", p, "-s", os.path.join(HERE, name + ".svg")], check=True)
        print("wrote", os.path.relpath(p, ROOT) + (" (+svg)" if cli else ""))
    if not cli:
        print("wavedrom-cli not found: SVG not updated (npm install -g wavedrom-cli)")


if __name__ == "__main__":
    main()
