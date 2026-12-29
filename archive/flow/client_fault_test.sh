#!/bin/sh
# Independent fault-injection exercise of the REAL SpiClient against RTL.
#
# Answers the explicit ask in docs/development-notes/gpt-spi-client-rtl-handoff.md: "Claude should
# independently exercise the real client with bad framing, delayed responses, additional
# swap/timeout phases and peer traffic, retaining its existing tests."
#
# Nothing under tools/host/ or src/bench/ is modified. The real client, the real codec
# and the real pin-level bridge run unchanged; faults are injected at the one seam the
# client exposes, its caller-supplied 17-byte transport. See
# tests/test_claude_client_faults.py for the contract being checked and why each fault
# class has a pass-through control.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/clientfaults
mkdir -p "$OUT"
rm -f "$OUT"/*.log "$OUT"/*.vvp "$OUT"/*.json 2>/dev/null

command -v iverilog.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/client_fault_test.sh"
  exit 1
}

# Icarus must run with the OSS CAD Suite off PATH; its lib directory shadows the MSYS2
# runtime DLLs and vvp.exe then segfaults, which looks like a result.
sim() { ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"; "$@" ); }

echo "independent client fault injection against the real RTL bridge"
for f in tools/host/spi_client.py tools/host/spi_host.py tools/host/spi_sim.py \
         src/bench/tb_spi_client_bridge.sv tests/test_claude_client_faults.py; do
  printf "  %-42s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"
done
echo

VVP="$OUT/bridge.vvp"
sim iverilog.exe -g2012 -Wall -s tb_spi_client_bridge -o "$VVP" \
    -c spi-host-proto.f src/bench/tb_spi_client_bridge.sv > "$OUT/compile.log" 2>&1
IVL_RC=$?
if [ "$IVL_RC" -ne 0 ] || [ ! -s "$VVP" ]; then
  echo "TOOL-ERROR bridge compile failed (exit $IVL_RC), see $OUT/compile.log"
  grep -iE "error" "$OUT/compile.log" | head -5 | sed 's/^/      /'
  exit 1
fi

# The test drives vvp itself through an interactive pipe, so it needs the same PATH
# treatment as any other Icarus invocation here. Python is resolved to an ABSOLUTE path
# FIRST: narrowing PATH for Icarus also hides the interpreter, which made this script
# report a FAIL that was really "python: command not found".
PYBIN=$(command -v python 2>/dev/null || command -v python3 2>/dev/null)
if [ -z "${PYBIN:-}" ]; then
  echo "TOOL-ERROR: no python interpreter on PATH"
  exit 1
fi
( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"
  "$PYBIN" tests/test_claude_client_faults.py \
      --runtime "$IVERILOG_BIN/vvp.exe" \
      --simulation "$VVP" \
      --out "$OUT" ) > "$OUT/run.log" 2>&1
RC=$?
cat "$OUT/run.log"

if [ "$RC" -ne 0 ]; then
  echo
  echo "FAIL client-faults: see $OUT/run.log"
  exit 1
fi
if ! grep -q "^PASS claude-client-faults:" "$OUT/run.log"; then
  echo
  echo "TOOL-ERROR client-faults: exited zero without a verdict line"
  exit 1
fi
exit 0
