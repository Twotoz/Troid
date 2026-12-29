#!/usr/bin/env bash
# iq_cap.v picks the capture edge away from the data transition
set -euo pipefail; cd "$(dirname "$0")"; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
for s in tb_iq_cap tb_iq_cap2; do iverilog -g2012 -s $s -o "$t/tb" tb_iq_cap.v ../rtl/rx/iq_cap.v; vvp -n "$t/tb" | grep PASS; done
