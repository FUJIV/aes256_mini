#!/usr/bin/env python3
"""Convert NIST CAVP AES KAT response files (.rsp) to vectors.hex.

usage: nist_kat2hex.py OUT.hex FILE.rsp [FILE.rsp ...]

Output line format (same as gen_vectors.py):
  <enc1dec0> <key:64 hex> <data_in:32 hex> <expected:32 hex>
Every vector is also cross-checked against the Python reference model.
"""
import sys

from gen_vectors import decrypt, encrypt


def parse(path):
    mode, cur = None, {}
    with open(path) as f:
        for raw in f:
            line = raw.strip()
            if line == "[ENCRYPT]":
                mode = 1
            elif line == "[DECRYPT]":
                mode = 0
            elif "=" in line:
                k, v = (s.strip() for s in line.split("=", 1))
                cur[k] = v.lower()
                if {"KEY", "PLAINTEXT", "CIPHERTEXT"} <= cur.keys():
                    yield mode, cur["KEY"], cur["PLAINTEXT"], cur["CIPHERTEXT"]
                    cur = {}


def main():
    out, files = sys.argv[1], sys.argv[2:]
    lines, n = [], {0: 0, 1: 0}
    for path in files:
        for mode, key, pt, ct in parse(path):
            assert mode in (0, 1) and len(key) == 64, path
            kb, pb, cb = bytes.fromhex(key), bytes.fromhex(pt), bytes.fromhex(ct)
            assert encrypt(kb, pb) == cb and decrypt(kb, cb) == pb, (path, key, pt)
            lines.append(f"1 {key} {pt} {ct}" if mode else f"0 {key} {ct} {pt}")
            n[mode] += 1
    with open(out, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"wrote {len(lines)} NIST KAT vectors (encrypt {n[1]}, decrypt {n[0]})")


if __name__ == "__main__":
    main()
