# NIST CAVP AES Known Answer Test vectors (AES-256 / ECB)

Source: NIST CAVP, "AES Known Answer Test (KAT) Vectors" (KAT_AES.zip, CAVS 11.1)
https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Algorithm-Validation-Program/documents/aes/KAT_AES.zip
(SHA-256 of the zip: a203b16c9246b2ebae31dee5de21a606be80cf78ceabaca37150236fa098eb60)

| File                | ENCRYPT | DECRYPT |
|---------------------|---------|---------|
| ECBGFSbox256.rsp    | 5       | 5       |
| ECBKeySbox256.rsp   | 16      | 16      |
| ECBVarKey256.rsp    | 256     | 256     |
| ECBVarTxt256.rsp    | 128     | 128     |
| total               | 405     | 405     |

Unmodified copies. Converted to the testbench format by `../nist_kat2hex.py`.
