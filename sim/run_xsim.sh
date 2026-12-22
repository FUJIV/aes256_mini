#!/bin/bash
# Run aes256_mini simulation with Vivado xsim.
#
#   usage: ./run_xsim.sh [options] kat                         NIST CAVP KAT (AES-256 ECB, 810 vectors)
#          ./run_xsim.sh [options] [num_random_vectors] [seed] random vectors (+ 4 known answers)
#
#   options:
#     -w      dump all signals to work/tb_aes256_mini.wdb (Vivado waveform database)
#     -v      dump all signals to work/tb_aes256_mini.vcd (VCD, e.g. for GTKWave)
#     -n N    simulate only the first N vectors
#             (default 8 when -w / -v is given, to keep the dump small)
#     -h      show this help
#
#   Vivado: set VIVADO to the install directory (e.g. export VIVADO=/opt/Xilinx/2025.2/Vivado),
#           or put xvlog / xelab / xsim on PATH beforehand.
#
#   view  : xsim --gui work/tb_aes256_mini.wdb    (or open it from the Vivado GUI)
#           gtkwave work/tb_aes256_mini.vcd
set -e
cd "$(dirname "$0")"

WDB=0
VCD=0
NVEC=
while getopts "wvn:h" opt; do
  case "${opt}" in
    w) WDB=1 ;;
    v) VCD=1 ;;
    n) NVEC=${OPTARG} ;;
    h) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) exit 1 ;;
  esac
done
shift $((OPTIND - 1))

if [ -n "${NVEC}" ] && ! [[ "${NVEC}" =~ ^[1-9][0-9]*$ ]]; then
  echo "ERROR: -n needs a positive integer" >&2
  exit 1
fi
if [ $((WDB + VCD)) -gt 0 ] && [ -z "${NVEC}" ]; then
  NVEC=8
  echo "INFO: waveform dump enabled, limiting to ${NVEC} vectors (use -n to change)"
fi

if [ -n "${VIVADO}" ]; then
  if [ ! -f "${VIVADO}/settings64.sh" ]; then
    echo "ERROR: ${VIVADO}/settings64.sh not found (check VIVADO)" >&2
    exit 1
  fi
  source "${VIVADO}/settings64.sh" > /dev/null
elif ! command -v xvlog > /dev/null 2>&1; then
  echo "ERROR: set VIVADO=<Vivado install dir> or add xvlog/xelab/xsim to PATH" >&2
  exit 1
fi

if [ "$1" = "kat" ]; then
  python3 nist_kat2hex.py vectors.hex nist_kat/*.rsp
else
  python3 gen_vectors.py "${1:-200}" "${2:-1}"
fi

mkdir -p work && cd work
rm -f tb_aes256_mini.wdb tb_aes256_mini.vcd
cp ../vectors.hex .
xvlog ../../src/aes256_mini_sbox.v ../../src/aes256_mini_ctrl.v ../../src/aes256_mini_state.v \
      ../../src/aes256_mini_keysched.v ../../src/aes256_mini_datapath.v ../../src/aes256_mini.v \
      ../tb_aes256_mini.v > xvlog.out
xelab -debug typical --timescale 1ns/1ps tb_aes256_mini -s tb_aes256_mini > xelab.out

# simulation control script
{
  [ "${WDB}" = 1 ] && echo "log_wave -recursive *"
  if [ "${VCD}" = 1 ]; then
    echo "open_vcd tb_aes256_mini.vcd"
    echo "log_vcd [get_objects -r /tb_aes256_mini/*]"
  fi
  echo "run all"
  [ "${VCD}" = 1 ] && echo "close_vcd"
  echo "quit"
} > run.tcl

XSIM_OPTS=(-tclbatch run.tcl)
[ "${WDB}" = 1 ] && XSIM_OPTS+=(-wdb tb_aes256_mini.wdb)
[ -n "${NVEC}" ] && XSIM_OPTS+=(-testplusarg "NVEC=${NVEC}")
xsim tb_aes256_mini "${XSIM_OPTS[@]}" | tee xsim.out

[ "${WDB}" = 0 ] && rm -f tb_aes256_mini.wdb   # xsim always creates an (empty) one
[ "${WDB}" = 1 ] && echo "INFO: waveform  -> sim/work/tb_aes256_mini.wdb ($(du -h tb_aes256_mini.wdb | cut -f1))"
[ "${VCD}" = 1 ] && echo "INFO: waveform  -> sim/work/tb_aes256_mini.vcd ($(du -h tb_aes256_mini.vcd | cut -f1))"
grep -q "^PASS" xsim.out
