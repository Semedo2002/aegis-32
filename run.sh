#!/usr/bin/env bash
# Build and run every AEGIS-32 test. Needs Icarus Verilog (iverilog + vvp).
#   ./run.sh               (100 trials per rate)
#   TRIALS=300 ./run.sh
# If iverilog was unpacked without root (see README), set IVL_ROOT to the
# extracted tree, e.g. IVL_ROOT=$HOME/eda/root
set -euo pipefail
cd "$(dirname "$0")"

TRIALS="${TRIALS:-100}"
if [[ -n "${IVL_ROOT:-}" ]]; then
    LIBDIR="$IVL_ROOT/usr/lib/x86_64-linux-gnu/ivl"
    IVERILOG=("$IVL_ROOT/usr/bin/iverilog" -B "$LIBDIR")
    VVP=("$IVL_ROOT/usr/bin/vvp" -M "$LIBDIR")
else
    IVERILOG=(iverilog)
    VVP=(vvp)
fi

mkdir -p build results
RTL="rtl/ecc_array.v rtl/tmr_reg.v rtl/aegis_soc.v"

echo "== [1/2] SECDED codec exhaustive test =="
"${IVERILOG[@]}" -g2005 -Wall -I rtl -o build/tb_secded.vvp tb/tb_secded.v
"${VVP[@]}" -n build/tb_secded.vvp | tee results/secded.log

echo "== [2/2] Radiation fault-injection campaign (trials/rate = $TRIALS) =="
"${IVERILOG[@]}" -g2005 -I rtl -o build/tb_seu.vvp $RTL tb/seu_harness.v tb/tb_seu_campaign.v
"${VVP[@]}" -n build/tb_seu.vvp +trials="$TRIALS" | tee results/campaign.log
