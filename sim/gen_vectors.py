#!/usr/bin/env python3
"""Generate AES-256 test vectors for tb_aes256_mini (pure Python reference).

Output: vectors.hex, one vector per line:
  <enc1dec0:1 hex> <key:64 hex> <data_in:32 hex> <expected:32 hex>
"""
import random
import sys


def xt(a):
    return ((a << 1) ^ (0x1b if a & 0x80 else 0)) & 0xff


def gmul(a, b):
    p = 0
    while b:
        if b & 1:
            p ^= a
        a = xt(a)
        b >>= 1
    return p


def _sbox():
    inv = [0] * 256
    for x in range(1, 256):
        for y in range(1, 256):
            if gmul(x, y) == 1:
                inv[x] = y
                break
    sb = []
    for x in range(256):
        b = inv[x]
        s = b
        for r in range(1, 5):
            s ^= ((b << r) | (b >> (8 - r))) & 0xff
        sb.append(s ^ 0x63)
    isb = [0] * 256
    for i, v in enumerate(sb):
        isb[v] = i
    return sb, isb


SBOX, ISBOX = _sbox()


def expand(key):
    w = [list(key[4 * i:4 * i + 4]) for i in range(8)]
    rcon = 1
    for i in range(8, 60):
        t = list(w[i - 1])
        if i % 8 == 0:
            t = t[1:] + t[:1]
            t = [SBOX[b] for b in t]
            t[0] ^= rcon
            rcon = xt(rcon)
        elif i % 8 == 4:
            t = [SBOX[b] for b in t]
        w.append([a ^ b for a, b in zip(w[i - 8], t)])
    return [sum(w[4 * r:4 * r + 4], []) for r in range(15)]


def mixcol(s, m):
    o = [0] * 16
    for c in range(4):
        for r in range(4):
            v = 0
            for k in range(4):
                v ^= gmul(s[4 * c + k], m[(k - r) % 4])
            o[4 * c + r] = v
    return o


def encrypt(key, pt):
    rk = expand(key)
    s = [a ^ b for a, b in zip(pt, rk[0])]
    for r in range(1, 15):
        s = [SBOX[s[4 * ((c + rr) % 4) + rr]] for c in range(4) for rr in range(4)]
        if r != 14:
            s = mixcol(s, [2, 3, 1, 1])
        s = [a ^ b for a, b in zip(s, rk[r])]
    return bytes(s)


def decrypt(key, ct):
    rk = expand(key)
    s = [a ^ b for a, b in zip(ct, rk[14])]
    for r in range(13, -1, -1):
        s = [ISBOX[s[4 * ((c - rr) % 4) + rr]] for c in range(4) for rr in range(4)]
        s = [a ^ b for a, b in zip(s, rk[r])]
        if r != 0:
            s = mixcol(s, [14, 11, 13, 9])
    return bytes(s)


KAT = [  # FIPS-197 C.3, SP800-38A F.1.5
    ("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
     "00112233445566778899aabbccddeeff", "8ea2b7ca516745bfeafc49904b496089"),
    ("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",
     "6bc1bee22e409f96e93d7e117393172a", "f3eed1bdb5d2a03c064b5a7e3db181f8"),
]


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rnd = random.Random(seed)
    lines = []
    for k, p, c in KAT:
        key, pt, ct = bytes.fromhex(k), bytes.fromhex(p), bytes.fromhex(c)
        assert encrypt(key, pt) == ct and decrypt(key, ct) == pt
        lines.append(f"1 {k} {p} {c}")
        lines.append(f"0 {k} {c} {p}")
    for _ in range(n):
        key = bytes(rnd.getrandbits(8) for _ in range(32))
        din = bytes(rnd.getrandbits(8) for _ in range(16))
        if rnd.getrandbits(1):
            lines.append(f"1 {key.hex()} {din.hex()} {encrypt(key, din).hex()}")
        else:
            out = decrypt(key, din)
            assert encrypt(key, out) == din
            lines.append(f"0 {key.hex()} {din.hex()} {out.hex()}")
    with open("vectors.hex", "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"wrote {len(lines)} vectors")


if __name__ == "__main__":
    main()
