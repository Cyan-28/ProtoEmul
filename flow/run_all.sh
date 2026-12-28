#!/bin/sh
# One entry command for every check group. Run from the repository root:
#   . flow/env.sh && sh flow/run_all.sh
#
# Failure policy: a group fails on a nonzero exit, on any line matching "FAIL",
# on an explicit tool error, or on a MISSING expected PASS marker. Grep exit
# status is never used to decide pass/fail.
STATUS=0
fail() { STATUS=1; echo "  >>> GROUP FAILED: $1"; }

# Icarus must run with the OSS CAD Suite off PATH. The suite's lib directory
# shadows the MSYS2 runtime DLLs and vvp.exe then segfaults at startup.
sim() { ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"; "$@" ); }

# run_sim <logfile> <expected PASS count> <label> -- checks markers, not grep status
check_log() {
  LOG="$1"; WANT="$2"; LABEL="$3"
  if [ ! -s "$LOG" ]; then fail "$LABEL (empty output / tool error)"; return; fi
  if grep -q "^FAIL" "$LOG"; then
    echo "  assertion failures:"; grep "^FAIL" "$LOG" | head -5
    fail "$LABEL"; return
  fi
  GOT=$(grep -c "^PASS" "$LOG")
  if [ "$GOT" -ne "$WANT" ]; then
    fail "$LABEL (expected $WANT PASS markers, got $GOT)"; return
  fi
  grep -hE "^PASS|^NOTE" "$LOG"
}

mkdir -p build/claude

# ---------------------------------------------------------------------------
# FORMAL TOOLCHAIN PROBE.
#
# sby.exe, yosys-smtbmc.exe and eqy.exe are unsigned 47,616-byte console-script
# stubs. On this machine they are blocked by a Device Guard (WDAC) policy, while
# the large real binaries (yosys, yosys-abc, bitwuzla, iverilog) run normally.
#
# Without this probe the formal groups fail with "expected N DONE(PASS), got 0",
# which reads like a verification failure when it is an environment one. A group
# that CANNOT RUN must never be reported as passing, and must not be reported as
# a design failure either. It is counted separately and the final verdict says so.
SKIPPED=0
FORMAL_OK=1
FORMAL_WHY=""
if ! sby.exe --help >/dev/null 2>&1; then
  FORMAL_OK=0
  FORMAL_WHY=$(sby.exe --help 2>&1 | head -1)
elif ! yosys-smtbmc.exe --help >/dev/null 2>&1; then
  FORMAL_OK=0
  FORMAL_WHY=$(yosys-smtbmc.exe --help 2>&1 | head -1)
fi
if [ "$FORMAL_OK" -eq 0 ]; then
  echo "################################################################"
  echo "TOOL-ERROR: the formal toolchain cannot be executed on this host."
  echo "  $FORMAL_WHY"
  echo "  Every sby-based group below is SKIPPED, not passed and not failed."
  echo "  Simulation, synthesis, area and structural groups are unaffected."
  echo "################################################################"
fi

# Solver working directories go under build/, NOT under formal/, via sby --prefix.
#
# WHY, AND A CORRECTION
# ---------------------
# This repository lives under OneDrive, whose sync can hold a file inside a solver
# working directory. The previous helper here cleared formal/<prefix>_*/ with retries and
# then continued on the stated grounds that "sby -f overwrites what it needs."
# THAT ASSUMPTION IS WRONG. When the removal is blocked, sby -f does not overwrite: it
# aborts the whole run with
#     ERROR: Directory 'store_latch_bmc' already exists, use -f to overwrite
# even though -f was passed. Group 9 failed that way twice, reporting 0 of 8 proofs while
# the proofs themselves were fine -- the same tasks with workdirs elsewhere give 8 of 8
# PASS. The lock survived killing every solver process, so it is held by the filesystem
# and not by a job of ours, and it can be neither deleted nor renamed.
#
# Writing workdirs elsewhere sidesteps the stuck path, keeps transient solver state out
# of a synced source directory, and leaves every sby file and reference to it unchanged.
SBYDIR=build/claude/sby
run_sby() {   # <sbyfile> <prefix> <logfile>
  _sby="$1"; _pfx="$2"; _log="$3"
  mkdir -p "$SBYDIR"
# A OneDrive lock can stop a previous working directory being removed, and sby -f does
# NOT recover from that: it aborts with "already exists, use -f to overwrite" even though
# -f was given (1b). So the removal is best-effort and the prefix is made UNIQUE per run,
# which means a stuck directory can never block a new one.
  rm -rf "$SBYDIR/$_pfx" "$SBYDIR/${_pfx}_"* 2>/dev/null
  ( cd formal && sby.exe -f --prefix "../$SBYDIR/${_pfx}_$$" "$_sby" ) > "$_log" 2>&1
  _rc=$?
  # A blocked workdir is a TOOL error, not a verification result. Narrow on purpose: it
  # requires sby to have produced no verdict at all.
  if grep -q "already exists, use -f to overwrite" "$_log" && ! grep -q "DONE (" "$_log"; then
    echo "  TOOL-ERROR sby could not create a working directory (file lock); no result claimed"
    return 99
  fi
  return $_rc
}
skip_formal() {
  SKIPPED=$((SKIPPED+1))
  echo "  >>> SKIPPED: $1 (formal toolchain blocked, no result claimed)"
}


echo "================ GROUP 1: source integrity ================"
# Derive the manifest list from what actually exists, so a new handoff cannot be
# silently omitted from source-integrity coverage.
#
# A manifest records the state of a file AT ITS HANDOFF. When the lead later edits
# a shared source, every older manifest pinning it necessarily stops matching.
# Treating that as a failure made this group permanently red and told me nothing,
# so mismatches are now classified by evidence rather than lumped together:
#
#   DRIFTED     the file is NEWER than the manifest pinning it. Expected during
#               active development. Informational, but every instance is named,
#               because a drifted file is covered by NO current integrity record.
#   UNEXPLAINED the file is NOT newer than the manifest. Content differs with no
#               edit to account for it. This is a hard failure.
#   MISSING     a manifest names a file that does not exist. Hard failure.
#
# The group fails on UNEXPLAINED or MISSING, never on DRIFTED alone.
MANIFESTS=$(ls docs/*-sources.sha256 | sed "s|docs/||; s|-sources.sha256||")
: > build/claude/g1.log
: > build/claude/g1_drift.txt
: > build/claude/g1_unexplained.txt
: > build/claude/g1_missing.txt
N_TOT=0
for m in $MANIFESTS; do
  F="docs/${m}-sources.sha256"
  if [ ! -f "$F" ]; then fail "source integrity (missing $F)"; continue; fi
  tr -d '\015' < "$F" | sha256sum -c - >> build/claude/g1.log 2>&1
  N_TOT=$(( N_TOT + $(grep -c . "$F") ))
  # Classify this manifest's mismatches.
  for bad in $(tr -d '\015' < "$F" | sha256sum -c - 2>/dev/null | grep ": FAILED\$" | sed "s/: FAILED\$//"); do
    if [ ! -f "$bad" ]; then
      echo "$m $bad" >> build/claude/g1_missing.txt
    elif [ "$bad" -nt "$F" ]; then
      echo "$m $bad" >> build/claude/g1_drift.txt
    else
      echo "$m $bad" >> build/claude/g1_unexplained.txt
    fi
  done
done
N_OK=$(grep -c ": OK\$" build/claude/g1.log)
N_MAN=$(echo $MANIFESTS | wc -w)
N_DRIFT=$(grep -c . build/claude/g1_drift.txt)
N_UNEXP=$(grep -c . build/claude/g1_unexplained.txt)
N_MISS=$(grep -c . build/claude/g1_missing.txt)
echo "  ${N_OK}/${N_TOT} entries match across ${N_MAN} handoff manifests"
echo "  drifted: ${N_DRIFT}   unexplained: ${N_UNEXP}   missing: ${N_MISS}"

if [ "$N_DRIFT" -gt 0 ]; then
  echo "  NOTE files edited after the manifest pinning them, so no current manifest covers them:"
  awk "{print \$2}" build/claude/g1_drift.txt | sort -u | sed "s/^/    /"
  echo "  NOTE the manifest owner should re-pin these; measurements against them"
  echo "       are only as good as the digest the measuring script records itself."
fi
if [ "$N_MISS" -gt 0 ]; then
  echo "  missing files named by a manifest:"; sed "s/^/    /" build/claude/g1_missing.txt
  fail "source integrity (${N_MISS} manifest entries name files that do not exist)"
fi
if [ "$N_UNEXP" -gt 0 ]; then
  echo "  UNEXPLAINED mismatches (content differs, file not newer than manifest):"
  sed "s/^/    /" build/claude/g1_unexplained.txt
  fail "source integrity (${N_UNEXP} unexplained mismatch(es))"
fi
# Every entry must be accounted for by exactly one of the four dispositions.
N_ACC=$(( N_OK + N_DRIFT + N_UNEXP + N_MISS ))
[ "$N_ACC" -eq "$N_TOT" ] || fail "source integrity (accounting gap: ${N_ACC} classified of ${N_TOT} entries)"

echo "================ GROUP 1b: this workstream's own files are all present ================"
# Every path in reports/claude-deliverables.sha256 must still EXIST.
#
# WHY THIS EXISTS
# ---------------
# Two harnesses of mine were destroyed by my own cleanup commands during this work:
# "rm -rf formal/store_gclk_*" matched formal/store_gclk_fv.sv as well as the solver
# working directories it was aimed at, and "rm -rf formal/guard_*" likewise matched
# formal/guard_fv.sv. Neither deletion announced itself. The first surfaced much later as
# a confusing group failure; the second surfaced as sby reporting
# "FileNotFoundError: 'guard_fv.sv'" three groups after the damage was done.
#
# A missing deliverable is caught here, in seconds, before anything that depends on it
# runs and reports something that looks like a verification failure.
#
# Only EXISTENCE is checked, not the hashes. The manifest covers this report, which is
# edited constantly, so a hash comparison would be red almost always and would therefore
# be ignored -- which is worse than not having it. Changed hashes are printed as
# information. Regenerating the manifest is deliberately NOT done here: it derives from
# the tree, so a deleted file would quietly drop out of it and the check would pass.
MANIFEST=reports/claude-deliverables.sha256
if [ ! -f "$MANIFEST" ]; then
  fail "deliverables manifest $MANIFEST is itself missing"
else
  MISSING=0; CHANGED=0; TOTAL=0
  while read -r h f; do
    f=${f#\*}
    [ -z "$f" ] && continue
    TOTAL=$((TOTAL+1))
    if [ ! -f "$f" ]; then
      echo "  MISSING $f"
      MISSING=$((MISSING+1))
    elif [ "$(sha256sum "$f" | awk '{print $1}')" != "$h" ]; then
      CHANGED=$((CHANGED+1))
    fi
  done < "$MANIFEST"
  echo "  $TOTAL files listed, $MISSING missing, $CHANGED changed since the manifest was written"
  if [ "$MISSING" -ne 0 ]; then
    fail "deliverables missing ($MISSING of $TOTAL); a cleanup glob most likely ate them"
  fi
fi

echo "================ GROUP 2: reproduce lead smoke tests ================"
: > build/claude/g2.log
for cfg in "32 1" "16 1" "16 0"; do
  set -- $cfg
  sim iverilog.exe -g2012 -Wall -s tb_storage_shift \
    -Ptb_storage_shift.DEPTH=$1 -Ptb_storage_shift.USE_LATCHES=$2 \
    -o build/claude/repro_$1_$2.vvp -c benchmark.f src/bench/tb_storage_shift.sv \
    >> build/claude/g2.log 2>&1
  sim vvp.exe build/claude/repro_$1_$2.vvp >> build/claude/g2.log 2>&1
done
check_log build/claude/g2.log 3 "lead smoke reproduction"

echo "================ GROUP 3: independent storage tests ================"
: > build/claude/g3.log
for cfg in "32 1" "16 1" "16 0"; do
  set -- $cfg
  sim iverilog.exe -g2012 -Wall -s tb_claude_storage \
    -Ptb_claude_storage.DEPTH=$1 -Ptb_claude_storage.USE_LATCHES=$2 \
    -o build/claude/c_$1_$2.vvp -c benchmark.f tests/tb_claude_storage.sv \
    >> build/claude/g3.log 2>&1
  sim vvp.exe build/claude/c_$1_$2.vvp >> build/claude/g3.log 2>&1
done
check_log build/claude/g3.log 3 "independent storage"

echo "================ GROUP 4: independent SHIFT tests ================"
: > build/claude/g4.log
sim iverilog.exe -g2012 -Wall -s tb_claude_shift \
  -o build/claude/shift.vvp src/pe_shift.v tests/tb_claude_shift.sv >> build/claude/g4.log 2>&1
sim vvp.exe build/claude/shift.vvp >> build/claude/g4.log 2>&1
check_log build/claude/g4.log 1 "independent SHIFT"

echo "================ GROUP 5: independent guard tests ================"
# NOTE: this harness is not width-portable below 3 bits. It drives literal
# deadlines (4, 5, 6) that truncate to zero at WATCHDOG_WIDTH=1 and are then
# rejected by the DUT, which is correct DUT behaviour and a harness limitation.
# T=1 itself is covered inside the W=8 run (case G5). W=1 remains a gap.
: > build/claude/g5.log
for W in 8 16; do
  sim iverilog.exe -g2012 -Wall -s tb_claude_guard \
    -Ptb_claude_guard.WATCHDOG_WIDTH=$W \
    -o build/claude/guard_$W.vvp src/pe_safe_drain.v tests/tb_claude_guard.sv \
    >> build/claude/g5.log 2>&1
  sim vvp.exe build/claude/guard_$W.vvp >> build/claude/g5.log 2>&1
done
check_log build/claude/g5.log 2 "independent guard"

echo "================ GROUP 6: formal (sby) ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  run_sby guard.sby guard build/claude/sby_guard.log
  SBY_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL|successful proof by" build/claude/sby_guard.log
  PASSCOUNT=$(grep -c "DONE (PASS" build/claude/sby_guard.log)
  if [ "$SBY_RC" -ne 0 ] || [ "$PASSCOUNT" -ne 3 ]; then
    fail "formal (expected 3 DONE(PASS), got $PASSCOUNT, rc=$SBY_RC)"
  fi
else
  skip_formal "formal (sby)"
fi

echo "================ GROUP 7: mutation detection ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  sh flow/mutation_test.sh > build/claude/g7.log 2>&1
  MUT_RC=$?
  grep -E "^MUTANT|simulation:|^PASS mutation|^FAIL mutation" build/claude/g7.log
  [ "$MUT_RC" -eq 0 ] || fail "mutation"
else
  skip_formal "mutation detection (its formal arm needs sby)"
fi

echo "================ GROUP 8: generic-cell synthesis ================"
sh flow/synth_benchmark.sh > build/claude/g8.log 2>&1 || fail "synthesis run"
for t in 32_1 16_1 16_0 32_0; do
  TOT=$(grep -A40 "design hierarchy" build/claude/synth_$t.log | grep -E "^\s+[0-9]+ cells" | tail -1 | tr -s ' ')
  echo "  DEPTH_LATCH=$t ->$TOT"
  [ -n "$TOT" ] || fail "synthesis stat $t"
done

echo "================ GROUP 9: storage formal (sby) ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  run_sby store.sby store build/claude/sby_store.log
  SBY2_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL|successful proof by" build/claude/sby_store.log
  P2=$(grep -c "DONE (PASS" build/claude/sby_store.log)
  if [ "$SBY2_RC" -ne 0 ] || [ "$P2" -ne 8 ]; then
    fail "storage formal (expected 8 DONE(PASS), got $P2, rc=$SBY2_RC)"
  fi
  # The layout reads each bank through selector cells; prove them equal to the plain read.
  run_sby wide_select.sby wide_select build/claude/sby_wide_select.log
  WS_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL" build/claude/sby_wide_select.log
  [ "$WS_RC" -eq 0 ] || fail "selector cells against the plain read (rc=$WS_RC)"
else
  skip_formal "storage formal (sby)"
fi

echo "================ GROUP 10: mapped-netlist isolation ================"
sh flow/isolation_check.sh > build/claude/g10.log 2>&1
ISO_RC=$?
grep -E "^DEPTH=|STORAGE reachable|>>>|^PASS isolation|^FAIL isolation" build/claude/g10.log
[ "$ISO_RC" -eq 0 ] || fail "isolation"

echo "================ GROUP 11: block formal, CNT and queues ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  # Prune EVERY blocks_* work directory, not a hand-listed subset: a task removed
  # from blocks.sby would otherwise leave a stale directory that still contains an
  # old model and log, and could be mistaken for current evidence.
  run_sby blocks.sby blocks build/claude/sby_blocks.log
  SBY3_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL|successful proof by" build/claude/sby_blocks.log
  P3=$(grep -c "DONE (PASS" build/claude/sby_blocks.log)
  if [ "$SBY3_RC" -ne 0 ] || [ "$P3" -ne 16 ]; then
    fail "block formal (expected 16 DONE(PASS), got $P3, rc=$SBY3_RC)"
  fi
else
  skip_formal "block formal, CNT and queues"
fi

echo "================ GROUP 12: structural, loops and latches ================"
sh flow/structural_check.sh > build/claude/g12.log 2>&1
ST_RC=$?
grep -E "^  (PASS|FAIL)|^---|^PASS structural|^FAIL structural|>>>" build/claude/g12.log
[ "$ST_RC" -eq 0 ] || fail "structural"

echo "================ GROUP 13: independent UART TX decode ================"
: > build/claude/g13.log
sim iverilog.exe -g2012 -Wall -s tb_claude_uart_tx \
  -o build/claude/uart.vvp -c uart-demo.f tests/tb_claude_uart_tx.sv \
  >> build/claude/g13.log 2>&1
sim vvp.exe build/claude/uart.vvp >> build/claude/g13.log 2>&1
check_log build/claude/g13.log 1 "independent UART TX"

echo "================ GROUP 14: UART decoder mutation ================"
sh flow/uart_mutation_test.sh > build/claude/g14.log 2>&1
UM_RC=$?
grep -E "^MUTANT|^PASS uart-mutation|^FAIL uart-mutation" build/claude/g14.log
[ "$UM_RC" -eq 0 ] || fail "uart mutation"

echo "================ GROUP 15: assembled channel formal ================"
# formal/channel_fv.sv was lost in October and rewritten on 26 December 2026. A missing
# INPUT is still reported as a skip, not as a verification result.
if [ ! -f formal/channel_fv.sv ]; then
  echo "  INPUT MISSING: formal/channel_fv.sv is absent, so no channel result is claimed."
  skip_formal "assembled channel formal (harness file missing, see GROUP 1b)"
elif [ "$FORMAL_OK" -eq 1 ]; then
  run_sby channel.sby channel build/claude/sby_channel.log
  SBY4_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL" build/claude/sby_channel.log
  P4=$(grep -c "DONE (PASS" build/claude/sby_channel.log)
  if [ "$SBY4_RC" -ne 0 ] || [ "$P4" -ne 4 ]; then
    fail "channel formal (expected 4 DONE(PASS), got $P4, rc=$SBY4_RC)"
  fi
  run_sby packet_fifo.sby packet_fifo build/claude/sby_packet_fifo.log
  SBYPF_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL" build/claude/sby_packet_fifo.log
  PPF=$(grep -c "DONE (PASS" build/claude/sby_packet_fifo.log)
  if [ "$SBYPF_RC" -ne 0 ] || [ "$PPF" -ne 3 ]; then
    fail "packet queue formal (expected 3 DONE(PASS), got $PPF, rc=$SBYPF_RC)"
  fi
  run_sby seq_ext.sby seq_ext build/claude/sby_seq_ext.log
  SBYSX_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL" build/claude/sby_seq_ext.log
  PSX=$(grep -c "DONE (PASS" build/claude/sby_seq_ext.log)
  if [ "$SBYSX_RC" -ne 0 ] || [ "$PSX" -ne 4 ]; then
    fail "extended sequencer formal (expected 4 DONE(PASS), got $PSX, rc=$SBYSX_RC)"
  fi
  run_sby prefetch.sby prefetch build/claude/sby_prefetch.log
  SBYPR_RC=$?
  grep -E "DONE \(PASS|DONE \(FAIL" build/claude/sby_prefetch.log
  PPR=$(grep -c "DONE (PASS" build/claude/sby_prefetch.log)
  if [ "$SBYPR_RC" -ne 0 ] || [ "$PPR" -ne 2 ]; then
    fail "instruction prefetch formal (expected 2 DONE(PASS), got $PPR, rc=$SBYPR_RC)"
  fi
else
  skip_formal "assembled channel formal"
fi

echo "================ GROUP 16: independent UART RX decode ================"
: > build/claude/g16.log
sim iverilog.exe -g2012 -Wall -s tb_claude_uart_rx   -o build/claude/urx.vvp -c uart-rx-demo.f tests/tb_claude_uart_rx.sv   >> build/claude/g16.log 2>&1
sim vvp.exe build/claude/urx.vvp >> build/claude/g16.log 2>&1
check_log build/claude/g16.log 1 "independent UART RX"

echo "================ GROUP 17: host image profile and CRC ================"
mkdir -p build/host-image
python tools/host/dev_image.py tools/host/examples/image-16-config.json   --output build/host-image/example.json --mem build/host-image/example.mem   > build/claude/g17_pack.log 2>&1
PACK_RC=$?
python tests/check_dev_image.py build/host-image/example.json > build/claude/g17.log 2>&1
CHK_RC=$?
grep -E "^PASS|^FAIL|  FAIL" build/claude/g17.log | head -6
if [ "$PACK_RC" -ne 0 ] || [ "$CHK_RC" -ne 0 ]; then
  fail "host image profile/CRC (pack rc=$PACK_RC, check rc=$CHK_RC)"
fi

echo "================ GROUP 18: prototype area, with source provenance ================"
# Measures the four storage variants of pe_programmable_proto against one pinned
# source digest, and carries a control arm proving that chparam + "synth -top"
# still fails, which is what the withdrawal of the tool-defect claim rests on.
# Area here is an ESTIMATE on a proxy library and discharges no gate.
bash flow/proto_area.sh > build/claude/g18.log 2>&1
PA_RC=$?
sed -n "4,12p" build/claude/g18.log
PA_MARK=$(grep -c "^PASS proto_area" build/claude/g18.log)
if [ "$PA_RC" -ne 0 ] || [ "$PA_MARK" -ne 1 ]; then
  fail "prototype area provenance (rc=$PA_RC, PASS markers=$PA_MARK)"
fi

echo "================ GROUP 19: sequencer formal, legality and retirement ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  # Delegated to flow/seq_formal.sh so the RTL and assembler digests are recorded
  # WITH the verdict. The legality predicate is derived from the assembler, so a
  # change to either file can invalidate the differential; that happened once and
  # is why the provenance is part of the check rather than a note.
  bash flow/seq_formal.sh > build/claude/g19.log 2>&1
  SEQ_RC=$?
  grep -E "RTL under proof|encoding source|cover statements reached|successful proof by|DONE \(FAIL|^FAIL|^PASS seq-formal|provenance:" build/claude/g19.log
  SEQ_MARK=$(grep -c "^PASS seq-formal" build/claude/g19.log)
  if [ "$SEQ_RC" -ne 0 ] || [ "$SEQ_MARK" -ne 1 ]; then
    fail "sequencer formal (rc=$SEQ_RC, PASS markers=$SEQ_MARK)"
  fi
else
  skip_formal "sequencer formal"
fi

echo "================ GROUP 20: sequencer harness mutation detection ================"
if [ "$FORMAL_OK" -eq 1 ]; then
  # Capture the production hash BEFORE the sweep, so the untouched-RTL check
  # below compares against the pre-sweep state rather than the post-sweep one.
  SEQ_SRC_HASH=$(sha256sum src/prototype/pe_seq_proto.v | cut -c1-64)
  bash flow/seq_mutation_test.sh > build/claude/g20.log 2>&1
  SM_RC=$?
  grep -E "^MUTANT|^PASS seq-mutation|^FAIL seq-mutation" build/claude/g20.log
  SM_MARK=$(grep -c "^PASS seq-mutation" build/claude/g20.log)
  if [ "$SM_RC" -ne 0 ] || [ "$SM_MARK" -ne 1 ]; then
    fail "sequencer mutation detection (rc=$SM_RC, PASS markers=$SM_MARK)"
  fi
  bash flow/seq_ext_mutation_test.sh > build/claude/g20ext.log 2>&1
  SX_RC=$?
  grep -E "^detected|^MISSED|^ERROR|^PASS|^FAIL" build/claude/g20ext.log
  [ "$SX_RC" -eq 0 ] || fail "extended sequencer mutation detection (rc=$SX_RC)"
  bash flow/prefetch_mutation_test.sh > build/claude/g20pre.log 2>&1
  PM_RC=$?
  grep -E "^detected|^MISSED|^ERROR|^PASS|^FAIL" build/claude/g20pre.log
  [ "$PM_RC" -eq 0 ] || fail "prefetch mutation detection (rc=$PM_RC)"
  # The production sequencer must be byte-identical after a mutation sweep.
  if [ "$(sha256sum src/prototype/pe_seq_proto.v | cut -c1-64)" != "$SEQ_SRC_HASH" ]; then
    fail "sequencer mutation left production RTL modified"
  else
    echo "  production pe_seq_proto.v unchanged by the sweep"
  fi
  echo
else
  skip_formal "sequencer harness mutation detection (pure sby)"
fi

echo "================ GROUP 21: independent program fit and encodings ================"
# Recomputes every supplied program word count AND encoding from the documented
# ISA tables, then compares against what the assembler emits. Program fit is the
# evidence that decides storage DEPTH, so it should not rest on a handoff table.
# The script runs its own negative control first and fails if a deliberately
# wrong encoding would go unnoticed.
python tests/check_program_fit.py > build/claude/g21.log 2>&1
PF_RC=$?
grep -E "negative control|words   16w|DEPTH CONSEQUENCE|needs [0-9]+ words|^PASS check_program_fit|^FAIL check_program_fit" build/claude/g21.log
PF_MARK=$(grep -c "^PASS check_program_fit" build/claude/g21.log)
if [ "$PF_RC" -ne 0 ] || [ "$PF_MARK" -ne 1 ]; then
  fail "program fit (rc=$PF_RC, PASS markers=$PF_MARK)"
fi

echo "================ GROUP 22: live channel swap, the headline claim ================"
# Two instances of the programmable top with bit-identical channel-0 stimulus;
# only one has its peer channel reprogrammed and re-committed mid-run. Channel 0
# must be bit-identical between them. Every variant is ALSO run with a deliberate
# channel-0 disturbance that the differential is required to detect, so a pass
# cannot come from a comparison that is incapable of failing.
bash flow/live_swap_test.sh > build/claude/g22.log 2>&1
LS_RC=$?
grep -E "DEPTH=|divergent cycles|^PASS live-swap|^FAIL live-swap|TOOL-ERROR" build/claude/g22.log
LS_MARK=$(grep -c "^PASS live-swap" build/claude/g22.log)
if [ "$LS_RC" -ne 0 ] || [ "$LS_MARK" -ne 1 ]; then
  fail "live channel swap (rc=$LS_RC, PASS markers=$LS_MARK)"
fi

echo "================ GROUP 23: independent SPI mode-0 wire check ================"
# Decodes MOSI, MISO, SCLK and CS against the documented mode-0 contract with my
# own peripheral model, across all four storage variants at both tested half
# periods. Every combination also runs a wrong-bit-order control that MUST be
# detected: an earlier revision of this test passed while double-pushing every
# byte, because the oracle and the wire were corrupted identically.
bash flow/spi_mode0_test.sh > build/claude/g23.log 2>&1
SPI_RC=$?
grep -E "DEPTH=|transactions,|^PASS spi-mode0|^FAIL spi-mode0|TOOL-ERROR" build/claude/g23.log
SPI_MARK=$(grep -c "^PASS spi-mode0" build/claude/g23.log)
if [ "$SPI_RC" -ne 0 ] || [ "$SPI_MARK" -ne 1 ]; then
  fail "SPI mode-0 wire check (rc=$SPI_RC, PASS markers=$SPI_MARK)"
fi

echo "================ GROUP 24: independent I2C probe on a resolved bus ================"
# Models the open-drain bus properly: both lines are the AND of all drivers with a
# pull-up, and the RESOLVED value is fed back into the design own input pins, so it
# reads the bus rather than its own drive. That closed loop is what makes
# acknowledgement and clock stretching testable. Every combination also runs a
# broken-bus control that MUST be detected.
bash flow/i2c_probe_test.sh > build/claude/g24.log 2>&1
I2C_RC=$?
grep -E "LATCH=|starts,|^PASS i2c-probe|^FAIL i2c-probe|TOOL-ERROR" build/claude/g24.log
I2C_MARK=$(grep -c "^PASS i2c-probe" build/claude/g24.log)
if [ "$I2C_RC" -ne 0 ] || [ "$I2C_MARK" -ne 1 ]; then
  fail "I2C probe on a resolved bus (rc=$I2C_RC, PASS markers=$I2C_MARK)"
fi

echo "================ GROUP 25: independent I2C write transactions ================"
# Host-paced write on the same resolved open-drain bus: address ACK then a data
# byte, an address NACK that stops by itself, an immediate STOP token, and a data
# NACK. Each variant also runs a broken-bus control that MUST be detected.
bash flow/i2c_write_test.sh > build/claude/g25.log 2>&1
IW_RC=$?
grep -E "LATCH=|starts,|^PASS i2c-write|^FAIL i2c-write|TOOL-ERROR" build/claude/g25.log
IW_MARK=$(grep -c "^PASS i2c-write" build/claude/g25.log)
if [ "$IW_RC" -ne 0 ] || [ "$IW_MARK" -ne 1 ]; then
  fail "I2C write transactions (rc=$IW_RC, PASS markers=$IW_MARK)"
fi

echo "================ GROUP 26: independent I2C multi-byte read ================"
# The roles invert here: this file transmits the data bytes and the CONTROLLER
# acknowledges them, so every intermediate ACK and the single final NACK are
# checked from the other side. Reads of length 1, 2 and 4 plus an address NACK
# give four intermediate acknowledgements and three final NACKs, asserted by
# arithmetic rather than observed. A broken-bus control MUST be detected.
bash flow/i2c_read_test.sh > build/claude/g26.log 2>&1
IR_RC=$?
grep -E "LATCH=|starts,|^PASS i2c-read|^FAIL i2c-read|TOOL-ERROR" build/claude/g26.log
IR_MARK=$(grep -c "^PASS i2c-read" build/claude/g26.log)
if [ "$IR_RC" -ne 0 ] || [ "$IR_MARK" -ne 1 ]; then
  fail "I2C multi-byte read (rc=$IR_RC, PASS markers=$IR_MARK)"
fi

echo "================ GROUP 27: independent I2C combined transfer ================"
# Write prefix, repeated START with no STOP between, read address, one target byte
# NACKed by the controller, one final STOP. One code path in the program serves both
# directions, so the decoder switches role per transfer: it samples and acknowledges
# on a write, and drives the byte and observes the controller NACK on the 0xff read.
# Two responses per transfer and none for control tokens are asserted by count.
bash flow/i2c_combined_test.sh > build/claude/g27.log 2>&1
IC_RC=$?
grep -E "LATCH=|starts |^PASS i2c-combined|^FAIL i2c-combined|TOOL-ERROR" build/claude/g27.log
IC_MARK=$(grep -c "^PASS i2c-combined" build/claude/g27.log)
if [ "$IC_RC" -ne 0 ] || [ "$IC_MARK" -ne 1 ]; then
  fail "I2C combined transfer (rc=$IC_RC, PASS markers=$IC_MARK)"
fi

echo "================ GROUP 28: RTL versus netlist equivalence, whole-module ================"
# Synthesis sits between the RTL every formal property is proven about and the netlist
# that gets fabricated. This compares each module AS A WHOLE, so no partition input
# is left free to take a value the surrounding design cannot produce -- the flaw that
# made the partitioned EQY run report failures that meant nothing (4w.3).
#
# This group is pinned loosely ON PURPOSE: it bounds the result from the bad side only, so
# that strengthening a module later is an improvement the suite accepts, while any
# regression fails here. It requires 19 modules attempted, all of them established,
# and at most 2 established only BOUNDED (pe_safe_drain and pe_activation, whose state
# machines synthesis re-encodes).
#
# pe_channel and the two top-level prototypes are NOT in this group: one arm-A pass over
# pe_channel takes about nine minutes. They run with EQUIV_DEEP=1 and are reported
# separately, so this group does not claim to cover the channel or the chip.
bash flow/equiv_miter.sh > build/claude/g28.log 2>&1
EQM_RC=$?
grep -E "UNBOUNDED|BOUNDED|UNESTABLISHED|out of scope|^PASS equiv-miter|^NOTE equiv-miter|TOOL-ERROR|modules attempted|of the established" build/claude/g28.log
EQM_MARK=$(grep -c "^PASS equiv-miter" build/claude/g28.log)
EQM_ATT_LINE=$(grep -E "^  [0-9]+ modules attempted:" build/claude/g28.log | tail -1)
EQM_SPLIT=$(grep -E "^  of the established:" build/claude/g28.log | tail -1)
# Extracted with grep -o rather than a sed backreference. An earlier revision used
# sed -E 's/.../p' and the backreference was lost in editing, leaving an EMPTY
# replacement, so every value came back blank and the gate failed on a healthy run.
EQM_ATT=$(echo "$EQM_ATT_LINE" | grep -oE "^  [0-9]+" | grep -oE "[0-9]+")
EQM_EST=$(echo "$EQM_ATT_LINE" | grep -oE "[0-9]+ established" | grep -oE "^[0-9]+")
EQM_UNE=$(echo "$EQM_ATT_LINE" | grep -oE "[0-9]+ unestablished" | grep -oE "^[0-9]+")
EQM_BND=$(echo "$EQM_SPLIT" | grep -oE "[0-9]+ bounded to depth" | grep -oE "^[0-9]+")
# An unparseable summary must FAIL, never default to something that passes.
[ -z "${EQM_ATT:-}" ] && EQM_ATT=0
[ -z "${EQM_EST:-}" ] && EQM_EST=0
[ -z "${EQM_UNE:-}" ] && EQM_UNE=99
[ -z "${EQM_BND:-}" ] && EQM_BND=99
if [ "$EQM_RC" -ne 0 ] || [ "$EQM_MARK" -ne 1 ]; then
  fail "RTL versus netlist equivalence (rc=$EQM_RC, PASS markers=$EQM_MARK)"
elif [ "$EQM_ATT" -ne 19 ] || [ "$EQM_EST" -ne 19 ] || [ "$EQM_UNE" -ne 0 ] || [ "$EQM_BND" -gt 2 ]; then
  fail "RTL versus netlist equivalence: $EQM_ATT attempted, $EQM_EST established, $EQM_UNE unestablished, $EQM_BND bounded; expected 19 / 19 / 0 / <=2"
fi

echo "================ GROUP 29: latch storage, unbounded ================"
# Closes what section 11 item 6 asked for: SP1 to SP6 proven unbounded for the LATCH
# variant under clk2fflogic, at both DEPTH=16 and DEPTH=32, through a harness with no
# $past in it. The latch variant is the only storage candidate 4r.6 leaves standing, so
# this was the surviving candidate with the weakest evidence.
#
# The script carries its own controls and reports SKIP rather than a verdict when sby is
# blocked, so only its single PASS marker is checked here. Its flip-flop control arm,
# latch-inference guard, cover counts and three mutants all have to hold for that marker
# to appear.
if [ "$FORMAL_OK" -eq 1 ]; then
  bash flow/store_gclk_formal.sh > build/claude/g29.log 2>&1
  GCLK_RC=$?
  grep -E "PROVEN unbounded|covers reached|DETECTED|MISSED|^PASS store-gclk|^FAIL store-gclk|^SKIP store-gclk|TOOL-ERROR" build/claude/g29.log
  GCLK_MARK=$(grep -c "^PASS store-gclk" build/claude/g29.log)
  GCLK_SKIP=$(grep -c "^SKIP store-gclk" build/claude/g29.log)
  if [ "$GCLK_SKIP" -eq 1 ]; then
    skip_formal "latch storage unbounded (sby blocked)"
  elif [ "$GCLK_RC" -ne 0 ] || [ "$GCLK_MARK" -ne 1 ]; then
    fail "latch storage unbounded (rc=$GCLK_RC, PASS markers=$GCLK_MARK)"
  fi
else
  skip_formal "latch storage unbounded (sby)"
fi

echo "================ GROUP 30: DIV event timer, unbounded ================"
# Closes section 11 item 7, which recorded DIV as bounded plus cover only. Every DIV
# property is now proven UNBOUNDED by property-directed reachability with nothing
# disabled, including the two that read the port-derived mirror of the capture
# registers.
#
# k-induction cannot do this and the script says so with evidence rather than hiding it:
# an arbitrary induction start state may hold periodic mode with a zero captured period,
# which the launch guard makes unreachable from reset but which induction cannot exclude,
# and the harness cannot read those registers to constrain them.
#
# Only the single PASS marker is checked here; the script carries its own cover and
# mutation controls and reports SKIP rather than a verdict when sby is blocked.
if [ "$FORMAL_OK" -eq 1 ]; then
  bash flow/div_formal.sh > build/claude/g30.log 2>&1
  DIV_RC=$?
  grep -E "PROVEN UNBOUNDED|covers reached|DETECTED|MISSED|INCONCLUSIVE|^PASS div-formal|^FAIL div-formal|^SKIP div-formal|TOOL-ERROR" build/claude/g30.log
  DIV_MARK=$(grep -c "^PASS div-formal" build/claude/g30.log)
  DIV_SKIP=$(grep -c "^SKIP div-formal" build/claude/g30.log)
  if [ "$DIV_SKIP" -eq 1 ]; then
    skip_formal "DIV unbounded (sby blocked)"
  elif [ "$DIV_RC" -ne 0 ] || [ "$DIV_MARK" -ne 1 ]; then
    fail "DIV unbounded (rc=$DIV_RC, PASS markers=$DIV_MARK)"
  fi
else
  skip_formal "DIV unbounded (sby)"
fi

echo "================ GROUP 31: input sync, loader and activation, unbounded ================"
# Three harnesses that blocks.sby runs BOUNDED only are now proven UNBOUNDED by
# reachability: the input synchroniser, the image loader and the activation controller.
# Nothing about the harnesses or the properties was weakened -- only the engine and the
# mode changed. The image loader is the P8 admission gate, so it is the consequential
# one.
#
# The script carries its own cover counts and a nine-mutant sweep, and it decides a
# SURVIVING mutant by equivalence-checking it against the original RTL rather than by
# judgement: a mutant proven equivalent is excused, anything else is a real coverage gap
# and fails. That sweep is what found the loader had no property constraining WHERE an
# accepted word lands, which LD11 now covers.
#
# Only the single PASS marker is checked here.
if [ "$FORMAL_OK" -eq 1 ]; then
  bash flow/pdr_formal.sh > build/claude/g31.log 2>&1
  PDR_RC=$?
  grep -E "PROVEN UNBOUNDED|covers reached|DETECTED|EQUIVALENT|MISSED|^PASS pdr-formal|^FAIL pdr-formal|^SKIP pdr-formal|TOOL-ERROR" build/claude/g31.log
  PDR_MARK=$(grep -c "^PASS pdr-formal" build/claude/g31.log)
  PDR_SKIP=$(grep -c "^SKIP pdr-formal" build/claude/g31.log)
  if [ "$PDR_SKIP" -eq 1 ]; then
    skip_formal "input sync, loader and activation unbounded (sby blocked)"
  elif [ "$PDR_RC" -ne 0 ] || [ "$PDR_MARK" -ne 1 ]; then
    fail "input sync, loader and activation unbounded (rc=$PDR_RC, PASS markers=$PDR_MARK)"
  fi
else
  skip_formal "input sync, loader and activation unbounded (sby)"
fi

echo "================ GROUP 32: deployed store, unbounded with local resets ================"
# Closes the obligation GPT raised against section 6b: that proof targets
# pe_program_store, the fixed area benchmark, while the chip builds
# pe_program_store_local with independent per-channel resets, per-channel one-hot pending
# and a read path zeroed by the reading channel's own reset.
#
# The headline property is cross-channel isolation in CONTINUOUS time with both channel
# resets free, which is the only form that can see a latch writing part-way through a
# high phase. The script carries the flip-flop control arm, a latch-inference guard,
# pinned cover counts and four mutants, and equivalence-checks any survivor.
if [ "$FORMAL_OK" -eq 1 ]; then
  bash flow/local_store_formal.sh > build/claude/g32.log 2>&1
  LS_RC=$?
  grep -E "PROVEN UNBOUNDED|covers reached|DETECTED|EQUIVALENT|MISSED|^PASS local-store|^FAIL local-store|^SKIP local-store|TOOL-ERROR" build/claude/g32.log
  LS_MARK=$(grep -c "^PASS local-store" build/claude/g32.log)
  LS_SKIP=$(grep -c "^SKIP local-store" build/claude/g32.log)
  if [ "$LS_SKIP" -eq 1 ]; then
    skip_formal "deployed store unbounded (sby blocked)"
  elif [ "$LS_RC" -ne 0 ] || [ "$LS_MARK" -ne 1 ]; then
    fail "deployed store unbounded (rc=$LS_RC, PASS markers=$LS_MARK)"
  fi
else
  skip_formal "deployed store unbounded (sby)"
fi

echo "================ GROUP 33: client fault injection, real client on RTL ================"
# Answers the explicit ask in docs/development-notes/gpt-spi-client-rtl-handoff.md. The REAL SpiClient,
# the real request/response codec and the real pin-level Icarus bridge all run
# unmodified; faults are injected at the one seam the client exposes, its
# caller-supplied 17-byte transport.
#
# The property that matters on hardware is CF2: the transport is invoked EXACTLY ONCE per
# command, so an operation whose outcome cannot be established is never silently
# retried. A blind retry of a command that may already have been applied is how you get
# two swaps instead of one.
#
# Eight fault classes, each paired with a pass-through control that MUST succeed, plus
# controls proving the UART wire comparison can disagree. Only the single PASS marker is
# checked here.
bash flow/client_fault_test.sh > build/claude/g33.log 2>&1
CFT_RC=$?
grep -E "^  (pass|FAIL)|^PASS claude-client-faults|^FAIL client-faults|TOOL-ERROR" build/claude/g33.log | tail -20
CFT_MARK=$(grep -c "^PASS claude-client-faults:" build/claude/g33.log)
CFT_BAD=$(grep -c "^  FAIL " build/claude/g33.log)
if [ "$CFT_RC" -ne 0 ] || [ "$CFT_MARK" -ne 1 ] || [ "$CFT_BAD" -ne 0 ]; then
  fail "client fault injection (rc=$CFT_RC, PASS markers=$CFT_MARK, failed checks=$CFT_BAD)"
fi

echo "================ GROUP 34: EDGE suppression and rearm, unbounded ================"
# Closes what section 11 item 9 recorded as not run: pe_edge had no formal harness at
# all. The property that matters is the rearm discard -- the reporting gate and the
# history update have different conditions, so a transition straddling a rearm must not
# be reported once the consumer has been told to forget it.
#
# The script carries its own cover counts, three of which exist to put a real transition
# in front of each suppression property, and a five-mutant BMC sweep in which each
# defect declares the property it must break.
if [ "$FORMAL_OK" -eq 1 ]; then
  bash flow/edge_formal.sh > build/claude/g34.log 2>&1
  EDG_RC=$?
  grep -E "PROVEN UNBOUNDED|covers reached|DETECTED|MISSED|UNEXPECTED|^PASS edge-formal|^FAIL edge-formal|^SKIP edge-formal|TOOL-ERROR" build/claude/g34.log
  EDG_MARK=$(grep -c "^PASS edge-formal" build/claude/g34.log)
  EDG_SKIP=$(grep -c "^SKIP edge-formal" build/claude/g34.log)
  if [ "$EDG_SKIP" -eq 1 ]; then
    skip_formal "EDGE suppression and rearm (sby blocked)"
  elif [ "$EDG_RC" -ne 0 ] || [ "$EDG_MARK" -ne 1 ]; then
    fail "EDGE suppression and rearm (rc=$EDG_RC, PASS markers=$EDG_MARK)"
  fi
else
  skip_formal "EDGE suppression and rearm (sby)"
fi

if [ "$STATUS" -ne 0 ]; then
  echo "ONE OR MORE GROUPS FAILED"
elif [ "$SKIPPED" -ne 0 ]; then
  echo "ALL RUNNABLE GROUPS PASS, $SKIPPED SKIPPED because the formal toolchain is blocked"
  echo "This is NOT a full pass: no formal result is claimed from this run."
else
  echo "ALL GROUPS PASS"
fi
exit $STATUS
