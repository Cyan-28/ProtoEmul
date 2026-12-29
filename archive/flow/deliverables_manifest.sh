#!/bin/sh
# Regenerate reports/claude-deliverables.sha256 from the files that actually
# exist in the Claude-owned directories.
#
# WHY IT IS DERIVED, NOT HAND-MAINTAINED
# --------------------------------------
# The source-integrity manifest list in flow/run_all.sh was hand-maintained and
# silently fell three handoffs behind: it checked 174 files when 229 had been
# delivered, and reported a clean pass throughout. This manifest had the same
# shape and the same risk, so it is now enumerated from the tree.
#
# Ownership comes from docs/development-notes/work-split.md: tests/, formal/, flow/ and generated
# reports/ are mine. Build outputs, solver working directories and generated
# mutants are excluded -- they are evidence, not deliverables, and they change
# on every run.
#
# Run from the repository root: sh flow/deliverables_manifest.sh
set -u
OUT=reports/claude-deliverables.sha256

# Deliverables are the files sitting DIRECTLY in tests/, formal/ and flow/, plus
# the flow/fpga/ constraint files. Everything deeper under formal/ is solver
# working state -- sby keeps a status.sqlite (and -wal/-shm) per configuration,
# which an earlier revision of this script duly hashed as a deliverable.
find tests formal flow -maxdepth 1 -type f 2>/dev/null > build/.deliverables.tmp
find flow/fpga -maxdepth 1 -type f 2>/dev/null >> build/.deliverables.tmp
# tests/programs holds assembly FIXTURES used only by my tests, such as the
# deliberately faulting program for cross-channel isolation. They are
# deliverables; protocol programs under programs/ belong to the lead and are
# covered by the lead's own manifests.
find tests/programs -maxdepth 1 -type f 2>/dev/null >> build/.deliverables.tmp

# Drop anything that is evidence or tool state rather than a source deliverable.
grep -vE "[.](log|stat|cmd|vcd|vvp|yw|smtc|sqlite|sqlite-wal|sqlite-shm)$" build/.deliverables.tmp > build/.deliverables.tmp2

# The two written reports. Other files in reports/ are generated tables.
for f in reports/claude-verification-status.md reports/claude-storage-acceptance.md; do
  [ -f "$f" ] && echo "$f" >> build/.deliverables.tmp2
done

sort -u build/.deliverables.tmp2 | while read -r f; do
  sha256sum "$f"
done > "$OUT"

N=$(grep -c . "$OUT")
echo "wrote $OUT with $N entries"
echo "verifying the manifest against the tree:"
if sha256sum -c "$OUT" > build/.deliverables.check 2>&1; then
  OK=$(grep -c ": OK$" build/.deliverables.check)
  echo "  $OK/$N verified"
  [ "$OK" -eq "$N" ] || { echo "FAIL deliverables: only $OK of $N verified"; exit 1; }
  echo "PASS deliverables: manifest derived from the tree and self-consistent"
else
  echo "FAIL deliverables: verification of the freshly written manifest failed"
  grep -v ": OK$" build/.deliverables.check | head -5 | sed "s/^/    /"
  exit 1
fi
rm -f build/.deliverables.tmp build/.deliverables.tmp2 build/.deliverables.check
