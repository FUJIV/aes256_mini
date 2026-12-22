#!/bin/bash
# Lock-step simulation: golden (verif/golden) vs refactored (src), Icarus Verilog.
#
#   usage: ./run_lockstep.sh kat                      NIST CAVP KAT (810 vectors)
#          ./run_lockstep.sh [num_random] [seed]      random vectors (+ 4 known answers)
#
# sim/tb_aes256_mini.v drives and checks the refactored core as usual;
# tb_lockstep.v adds the golden core on the same inputs and compares the
# output ports and all registers / storage bytes at every clock cycle.
set -e
cd "$(dirname "$0")"
WORK=work
mkdir -p ${WORK}

if [ "$1" = "kat" ]; then
  (cd ../sim && python3 nist_kat2hex.py ../verif/${WORK}/vectors.hex nist_kat/*.rsp)
else
  (cd ../sim && python3 gen_vectors.py "${1:-200}" "${2:-1}" && mv vectors.hex ../verif/${WORK}/vectors.hex)
fi

# golden copy with renamed modules so that both cores can live in one simulation
sed 's/\baes256_mini\b/aes256_mini_golden/; s/\baes256_mini_sbox\b/aes256_mini_sbox_golden/g' \
  golden/aes256_mini.v > ${WORK}/aes256_mini_golden.v
sed 's/\baes256_mini_sbox\b/aes256_mini_sbox_golden/' \
  golden/aes256_mini_sbox.v > ${WORK}/aes256_mini_sbox_golden.v

cd ${WORK}
iverilog -g2012 -s tb_lockstep -o lockstep.vvp \
  ../../src/aes256_mini_sbox.v ../../src/aes256_mini_ctrl.v ../../src/aes256_mini_state.v \
  ../../src/aes256_mini_keysched.v ../../src/aes256_mini_datapath.v ../../src/aes256_mini.v \
  aes256_mini_sbox_golden.v aes256_mini_golden.v \
  ../../sim/tb_aes256_mini.v ../tb_lockstep.v
vvp -n lockstep.vvp | tee lockstep.out | grep -E "PASS|FAIL|ERROR|MISMATCH|cyc"
grep -q "^PASS" lockstep.out && grep -q "^LOCKSTEP PASS" lockstep.out
