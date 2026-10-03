#!/bin/sh
# Independent SPI mode-0 wire check: single-byte and multi-byte bursts, across
# storage variants and both tested half-period settings.
#
# WHY: SPI drives the storage-depth decision, because the four-byte burst program
# is the first program a 16-word bank cannot hold. All prior SPI evidence is the
# lead's. This decodes the four wires against the documented mode-0 contract with
# my own peripheral model.
#
# EACH COMBINATION IS RUN TWICE:
#   normal      MOSI decoded MSB first, per the contract; must PASS
#   +lsbfirst   MOSI decoded LSB first, contradicting the contract; the wire
#               comparison MUST then fail
#
# The second arm is not optional. An earlier revision of this test reported a
# clean PASS while pushing every byte twice: the oracle and the wire were
# corrupted identically, so the comparison agreed on garbage. A comparison that
# cannot fail is not evidence.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/spimode0
mkdir -p "$OUT"
# Clear stale per-run artifacts. Logs from an earlier configuration sitting in
# this directory once made a superseded failure look like a current result.
rm -f "$OUT"/*.log "$OUT"/*.vvp 2>/dev/null
FAILED=0

command -v iverilog.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/spi_mode0_test.sh"
  exit 1
}

# Icarus must run with the OSS CAD Suite off PATH; its lib directory shadows the
# MSYS2 runtime DLLs and vvp.exe then segfaults, which looks like a result.
sim() { ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"; "$@" ); }

ASM=tools/assembler/proto_asm.py

# build_images <depth> <H> <program> <tagbase>
build_images() {
  DEPTH="$1"; H="$2"; PROG="$3"; TAGB="$4"
  DIR="$OUT/img_${DEPTH}_${H}_$(basename "$PROG" .asm)"
  rm -rf "$DIR"; mkdir -p "$DIR"
  # Bank discipline: bank 0 is ACTIVE at reset and the loader refuses writes to the
  # active bank, so images are staged in bank 1 and promoted by commit.
  # SPI configuration per the handoff: width 8, MSB first, count 16 half-cycles,
  # first delay = period = H.
  python "$ASM" "programs/$PROG" --out-dir "$DIR/spi" --depth "$DEPTH" --channel 0 --bank 1 --tag "$TAGB" --period "$H" --count 16 --width 8 --msb-first > "$DIR/gen.log" 2>&1 || return 1
  # The peer runs an ordinary UART TX program, so the SPI channel is never the
  # only thing executing.
  python "$ASM" programs/uart_tx_8n1_proto.asm --out-dir "$DIR/uart" --depth "$DEPTH" --channel 1 --bank 1 --tag 0x3ff --period 8 --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  return 0
}

# run_combo <depth> <latch> <H> <bytes_per_cs> <bytes> <program> <tagbase>
run_combo() {
  DEPTH="$1"; LATCH="$2"; H="$3"; BPC="$4"; NB="$5"; PROG="$6"; TAGB="$7"
  TAG="d${DEPTH}_l${LATCH}_h${H}_b${BPC}"
  VVP="$OUT/$TAG.vvp"

  if ! build_images "$DEPTH" "$H" "$PROG" "$TAGB"; then
    echo "  $TAG: TOOL-ERROR image generation failed"
    FAILED=1; return
  fi
  DIR="$OUT/img_${DEPTH}_${H}_$(basename "$PROG" .asm)"

  rm -f "$VVP"
  sim iverilog.exe -g2012 -s tb_claude_spi_mode0 \
      -Ptb_claude_spi_mode0.DEPTH="$DEPTH" \
      -Ptb_claude_spi_mode0.USE_LATCHES="$LATCH" \
      -Ptb_claude_spi_mode0.HALF="$H" \
      -Ptb_claude_spi_mode0.BYTES_PER_CS="$BPC" \
      -Ptb_claude_spi_mode0.BYTES="$NB" \
      -o "$VVP" -c programmable-proto.f tests/tb_claude_spi_mode0.sv \
      > "$OUT/$TAG.build.log" 2>&1
  IVL_RC=$?
  if [ "$IVL_RC" -ne 0 ] || [ ! -s "$VVP" ]; then
    echo "  $TAG: TOOL-ERROR compile failed (exit $IVL_RC), see $OUT/$TAG.build.log"
    FAILED=1; return
  fi

  IMGS="+spi=$DIR/spi/image.mem +uart=$DIR/uart/image.mem"

  sim vvp.exe "$VVP" $IMGS > "$OUT/$TAG.normal.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.normal.log"
    FAILED=1; return
  fi
  if [ ! -s "$OUT/$TAG.normal.log" ]; then
    echo "  $TAG: TOOL-ERROR empty simulation output"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-spi-mode0:" "$OUT/$TAG.normal.log"; then
    NORMAL=pass
  elif grep -q "^FAIL" "$OUT/$TAG.normal.log"; then
    NORMAL=fail
  else
    echo "  $TAG: TOOL-ERROR no verdict in the normal run"
    FAILED=1; return
  fi

  sim vvp.exe "$VVP" +lsbfirst $IMGS > "$OUT/$TAG.negctl.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.negctl.log"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-spi-mode0-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=detected
  elif grep -q "^FAIL claude-spi-mode0-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=MISSED
  else
    echo "  $TAG: TOOL-ERROR no verdict in the negative control run"
    FAILED=1; return
  fi

  EVID=$(grep "^  evidence:" "$OUT/$TAG.normal.log" | head -1 | sed 's/^  evidence: //')
  if [ "$NORMAL" = pass ] && [ "$NEGCTL" = detected ]; then
    echo "  DEPTH=$DEPTH LATCH=$LATCH H=$H bytes/CS=$BPC: contract holds; wrong bit order IS detected"
    echo "      $EVID"
  else
    echo "  DEPTH=$DEPTH LATCH=$LATCH H=$H bytes/CS=$BPC: contract=$NORMAL negative-control=$NEGCTL"
    [ "$NORMAL" = fail ] && grep "^FAIL" "$OUT/$TAG.normal.log" | head -4 | sed 's/^/        /'
    [ "$NEGCTL" = MISSED ] && echo "        a wrong MOSI bit order went undetected"
    FAILED=1
  fi
}

echo "independent SPI mode-0 wire check: MOSI, MISO, SCLK and CS against the contract"
echo "  my own peripheral model; oracles are the host-accepted bytes and the bits"
echo "  this test drove on MISO. Each combination also runs a wrong-bit-order"
echo "  control that MUST be detected."
echo

echo "single byte per chip select, both half periods, all four storage variants:"
for H in 4 7; do
  run_combo 16 0 "$H" 1 6 spi_master_mode0_proto.asm 0x300
  run_combo 16 1 "$H" 1 6 spi_master_mode0_proto.asm 0x300
  run_combo 32 0 "$H" 1 6 spi_master_mode0_proto.asm 0x300
  run_combo 32 1 "$H" 1 6 spi_master_mode0_proto.asm 0x300
done

echo
echo "two bytes per chip select (16 words, exactly fills a 16-word bank):"
run_combo 16 0 4 2 6 spi_master_mode0_burst2_proto.asm 0x310
run_combo 16 1 4 2 6 spi_master_mode0_burst2_proto.asm 0x310
run_combo 32 1 4 2 6 spi_master_mode0_burst2_proto.asm 0x310

echo
echo "four bytes per chip select (26 words, REQUIRES a 32-word bank):"
run_combo 32 0 4 4 8 spi_master_mode0_burst4_proto.asm 0x320
run_combo 32 1 4 4 8 spi_master_mode0_burst4_proto.asm 0x320

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS spi-mode0: 13 combinations satisfy the mode-0 contract, 13 controls fired"
else
  echo "FAIL spi-mode0: at least one combination failed or one control missed"
  exit 1
fi
