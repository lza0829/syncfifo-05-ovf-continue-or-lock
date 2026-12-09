#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"

RTL="rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v"

iverilog -g2012 -I rtl -o "$OUT/tb_overflow.vvp" \
  $RTL tb/tb_overflow.v
vvp "$OUT/tb_overflow.vvp" | tee "$OUT/overflow.log"
grep -q "OVERFLOW_PASS" "$OUT/overflow.log"

echo "OVERFLOW_SUITE_PASS" | tee -a "$OUT/overflow.log"
