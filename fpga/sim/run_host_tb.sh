#!/usr/bin/env bash
# host_link.v at nominal and +-1.5 % baud
set -euo pipefail; cd "$(dirname "$0")"; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
for k in 1.015 1.0 0.985; do iverilog -g2012 -Ptb_host.SKEW=$k -o "$t/tb" tb_host.v ../rtl/top/host_link.v; vvp -n "$t/tb" | grep PASS; done
