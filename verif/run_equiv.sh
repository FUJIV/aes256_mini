#!/bin/bash
# Formal equivalence check: src/ (refactored) vs verif/golden/ (commit 03c7c14).
#
#   usage: ./run_equiv.sh            (needs yosys >= 0.33 on PATH)
#
# Method (yosys equiv_*):
#   1. Both designs are elaborated, fully flattened (keep_hierarchy removed)
#      and their storage arrays are mapped to plain registers (memory_map).
#   2. Registers are paired by verif/regmap.txt (every register of both sides
#      must be paired, checked below).  Asynchronous resets are modelled with
#      async2sync (applied to both sides after pairing).
#   3. equiv_make creates one $equiv per paired register and per output port;
#      equiv_simple + equiv_induct prove them all by temporal induction, i.e.
#      the next-state functions and outputs are identical in EVERY state
#      (reachable or not), not only along simulated traces.
#   4. equiv_status -assert fails if any $equiv is unproven.
set -e
cd "$(dirname "$0")"
SRC=${SRC:-../src}
GOLD=golden
WORK=work
mkdir -p ${WORK}

GATE_FILES="${SRC}/aes256_mini_sbox.v ${SRC}/aes256_mini_ctrl.v ${SRC}/aes256_mini_state.v \
${SRC}/aes256_mini_keysched.v ${SRC}/aes256_mini_datapath.v ${SRC}/aes256_mini.v"
GOLD_FILES="${GOLD}/aes256_mini_sbox.v ${GOLD}/aes256_mini.v"

# common preparation of one design
prep() {
  cat <<YS
hierarchy -top aes256_mini
proc
setattr -mod -unset keep_hierarchy *
setattr -unset keep_hierarchy */*
flatten
opt_clean
memory -nomap
memory_map
opt_clean
YS
}

# rename commands for the refactored design (regmap.txt)
renames() {
  grep -v '^\s*#' regmap.txt | grep -v '^\s*$' | while read -r g o; do
    if [[ "$g" == *"[*]" ]]; then
      gb=${g%\[\*\]}; ob=${o%\[\*\]}
      for i in $(seq 0 31); do echo "rename ${gb}[$i] ${ob}[$i]"; done
    else
      [ "$g" != "$o" ] && echo "rename $g $o"
    fi
  done
}

{
  echo "read_verilog ${GOLD_FILES}"
  prep
  echo "rename aes256_mini gold"
  echo "design -stash gold_d"
  echo "read_verilog ${GATE_FILES}"
  prep
  echo "rename aes256_mini gate"
  echo "cd gate"
  # arrays are 16 or 32 deep: rename only the elements that exist
  renames > ${WORK}/rename_all.ys
  echo "script ${WORK}/rename_all.ys"
  echo "cd .."
  echo "design -stash gate_d"
  echo "design -copy-from gold_d -as gold gold"
  echo "design -copy-from gate_d -as gate gate"
  echo "tee -o ${WORK}/gold_regs.txt select -list gold/t:*dff* %co1:+[Q] gold/w:* %i"
  echo "tee -o ${WORK}/gate_regs.txt select -list gate/t:*dff* %co1:+[Q] gate/w:* %i"
  echo "equiv_make gold gate equiv"
  echo "hierarchy -top equiv"
  echo "async2sync"
  echo "equiv_simple -seq 5"
  echo "equiv_induct -seq 5"
  echo "tee -o ${WORK}/equiv_status.txt equiv_status -assert"
} > ${WORK}/equiv.ys

# rename script: drop element renames that do not exist (16-deep key banks)
python3 - "${WORK}/rename_all.ys" <<'PY'
import re, sys
p = sys.argv[1]
out = []
for line in open(p):
    m = re.match(r"rename (\S+)\[(\d+)\] (\S+)\[(\d+)\]", line)
    if m and ("ram_even" in m.group(1) or "ram_odd" in m.group(1)) and int(m.group(2)) > 15:
        continue
    out.append(line)
open(p, "w").writelines(out)
PY

yosys -l ${WORK}/equiv.log -q -s ${WORK}/equiv.ys

# every register of both sides must have a partner of the same name
sed 's|^[^/]*/||' ${WORK}/gold_regs.txt | grep . | sort > ${WORK}/gold_regs.sorted
sed 's|^[^/]*/||' ${WORK}/gate_regs.txt | grep . | sort > ${WORK}/gate_regs.sorted
if ! diff ${WORK}/gold_regs.sorted ${WORK}/gate_regs.sorted > ${WORK}/regs.diff; then
  echo "FAIL: unpaired registers (see verif/regmap.txt):"; cat ${WORK}/regs.diff
  exit 1
fi
nreg=$(grep -c . ${WORK}/gold_regs.sorted)
echo "registers paired : ${nreg} (golden) = ${nreg} (refactored)"
grep -E "Found|unproven" ${WORK}/equiv_status.txt
echo "PASS: refactored RTL is equivalent to verif/golden (all \$equiv proven by induction)"
