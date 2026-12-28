#!/bin/bash
# Each planted bug in pe_prefetch must fail formal/prefetch_fv.sv by a named assertion.
# Production RTL is only read. Run from the repository root after: . flow/env.sh
SRC=src/pe_prefetch.v; OUT=build/prefetchmut; mkdir -p $OUT; rm -f $OUT/*.result
mutant() { # name, exact old text, new text
  D=$OUT/$1; mkdir -p "$D"; cp formal/prefetch_fv.sv src/prototype/pe_seq_proto.v "$D/"
  sed "s|\.\./src/prototype/||;s|\.\./src/||;s|^prove: mode prove|prove: mode bmc|;s|^prove: depth 3|prove: depth 7|" formal/prefetch.sby > "$D/m.sby"
  python - "$SRC" "$D/pe_prefetch.v" "$2" "$3" <<'P' || { echo "ERROR $1: pattern not found once" | tee "$D.result"; return; }
import sys
text = open(sys.argv[1], encoding="utf-8").read()
if text.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(sys.argv[3], sys.argv[4]))
P
  ( cd "$D" && sby.exe -f m.sby prove > log 2>&1 )
  HIT=$(grep -oE "failed assertion prefetch_fv\.[a-z_]+" "$D/log" | head -1)
  if [ -n "$HIT" ]; then echo "detected $1: $HIT"; else echo "MISSED $1"; fi | tee "$D.result"
}
mutant jbit_loses_high_target "jbit ? instruction_q[11]" "1'b0 ? instruction_q[11]" &
mutant far_jump_stays_in_this_half "away_far_o = instruction_q[15]" "away_far_o = 1'b0" &
mutant loop_mistaken_for_far_jump "instruction_q[11] && instruction_q[9]" "instruction_q[9]" & wait
mutant skip_goes_one_too_far "target[AW-1:0] : after_next" "target[AW-1:0] : after_next + 1'b1" &
mutant follows_wrong_word_after_jump "after_away : after_next" "after_next : after_next" &
mutant second_copy_lags "ahead_1_n_q <= ~ahead_next" "ahead_1_n_q <= ~ahead_q" & wait
mutant start_keeps_old_address "start_q <= 1; ahead_q <= 0;" "start_q <= 1;" &
mutant start_not_fetched "start_q || retire_i" "retire_i" & wait
N=$(grep -l "^detected" $OUT/*.result | wc -l)
if [ "$N" -eq 8 ]; then echo "PASS prefetch-mutation: 8/8 detected"; else echo "FAIL prefetch-mutation: $N/8 detected"; exit 1; fi
