#!/bin/sh
# Mutation check for the INDEPENDENT UART TX decoder in tests/tb_claude_uart_tx.sv.
#
# The lead reports catching a low stop bit and reversed data-bit order with their
# own checker. This repeats that against my decoder, which reads only the resolved
# TX line, to show the independent path detects the same defects.
#
# Production RTL is never modified; each mutant is a temporary copy under build/mut.
# A mutant that fails to build, or that produces no assertion failure and no PASS
# marker, is reported as a TOOL-ERROR and fails the group.
#
# Entry command for the UART mutation group. Run from the repository root after
#   . flow/env.sh
set -e
mkdir -p build/mut
FAILED=0
SRC=src/demo/pe_uart_tx_demo.v

# Icarus must run with the OSS CAD Suite off PATH; its lib shadows the MSYS2
# runtime DLLs and vvp.exe then segfaults at startup.
run_mutant() {
  NAME="$1"; OLD="$2"; NEW="$3"; DESC="$4"
  DIR="build/mut/$NAME"
  rm -rf "$DIR"; mkdir -p "$DIR/demo"
  OLD="$OLD" NEW="$NEW" OUT="$DIR/demo/pe_uart_tx_demo.v" SRCF="$SRC" python -c "
import io, os, sys
s = io.open(os.environ['SRCF'], encoding='utf-8').read()
old = os.environ['OLD']; new = os.environ['NEW']
if s.count(old) != 1:
    sys.exit('anchor not found exactly once: %d' % s.count(old))
m = s.replace(old, new)
if m == s: sys.exit('mutation produced no change')
io.open(os.environ['OUT'], 'w', encoding='utf-8', newline='\n').write(m)
" || { echo "MUTANT $NAME: ERROR building mutant"; FAILED=1; return; }

  # Source list with the demo swapped for the mutant.
  grep -v "pe_uart_tx_demo.v" uart-demo.f > "$DIR/files.f"
  echo "$DIR/demo/pe_uart_tx_demo.v" >> "$DIR/files.f"

  ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"
    iverilog -g2012 -s tb_claude_uart_tx -o "$DIR/uart.vvp" \
      -c "$DIR/files.f" tests/tb_claude_uart_tx.sv > "$DIR/build.log" 2>&1
    vvp "$DIR/uart.vvp" > "$DIR/sim.log" 2>&1 ) || true

  if [ ! -s "$DIR/sim.log" ]; then
    echo "MUTANT $NAME [$DESC]: TOOL-ERROR (empty output)"; FAILED=1
  elif grep -q "^PASS claude-uart-tx" "$DIR/sim.log"; then
    echo "MUTANT $NAME [$DESC]: UNDETECTED - decoder gap"; FAILED=1
  elif grep -q "^FAIL: " "$DIR/sim.log"; then
    N=$(grep -c "^FAIL: " "$DIR/sim.log")
    echo "MUTANT $NAME [$DESC]: detected ($N assertion failures)"
    grep -m1 "^FAIL: " "$DIR/sim.log" | sed 's/^/        first: /'
  else
    echo "MUTANT $NAME [$DESC]: TOOL-ERROR (no PASS and no assertion failure)"; FAILED=1
  fi
}

run_mutant "u_low_stop" \
  "remaining > 2 ? serial : 1'b1" \
  "remaining > 2 ? serial : 1'b0" \
  "stop bit driven low"

run_mutant "u_bit_order" \
  ".lsb_first_i(1'b1)" \
  ".lsb_first_i(1'b0)" \
  "data bits transmitted most significant first"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS uart-mutation: independent decoder detects every injected framing defect"
else
  echo "FAIL uart-mutation"
  exit 1
fi
