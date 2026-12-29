#!/bin/bash
# Each planted bug must fail formal/seq_ext_fv.sv. Only a named failed assertion counts.
# The first two are bugs that proof really found. Production RTL is only read.
# Run from the repository root after: . flow/env.sh
SRC=src/prototype/pe_seq_proto.v; OUT=build/seqextmut; mkdir -p $OUT; rm -f $OUT/*.result
mutant() { # name, exact old text, new text
  D=$OUT/$1; rm -rf "$D"; mkdir -p "$D"; cp formal/seq_ext_fv.sv "$D/"
  sed "s|\.\./src/prototype/||" formal/seq_ext.sby > "$D/m.sby"
  python - "$SRC" "$D/pe_seq_proto.v" "$2" "$3" <<'P' || { echo "ERROR $1: pattern not found once" | tee "$D.result"; return; }
import sys
text = open(sys.argv[1], encoding="utf-8").read()
if text.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(sys.argv[3], sys.argv[4]))
P
  ( cd "$D" && sby.exe -f m.sby ext64_bmc > log 2>&1 )
  HIT=$(grep -oE "failed assertion seq_ext_fv\.[a-z_]+" "$D/log" | head -1)
  if [ -n "$HIT" ]; then echo "detected $1: $HIT"; else echo "MISSED $1"; fi | tee "$D.result"
}
mutant branch_overwrites_loop "if(instruction_i[11:8]==4'h1) loop" "if(instruction_i[8]) loop" &
mutant second_qualify_skips_wait "(qualified && execution_allowed_i)) begin" "1'b0) begin" &
mutant line_without_ownership "legal_kind && (!line_kind || line_present_i)" "legal_kind" &
mutant good_ignores_lost_bytes "line_good_i && !rx_lost_i" "line_good_i" & wait
mutant jbit_loses_high_target "{instruction_i[11],instruction_i[4:0]}" "{1'b0,instruction_i[4:0]}" &
mutant safe_ignores_line "!(EXTENDED!=0 && line_busy_i)" "1" &
mutant get_shifts_without_byte "if(line_get_byte_i) accum" "accum" &
mutant match0_uses_match1 "3'd6: condition=(accumulator_q[15:0]==match_i[15:0])" "3'd6: condition=(accumulator_q[15:0]==match_i[31:16])" & wait
mutant skne_always_skips "(skip_ne && !same_byte)" "skip_ne" &
mutant end_always_sends_crc "assign line_end_crc_o=(sub==LENDCRC)" "assign line_end_crc_o=1" & wait
mutant jpin_ignores_level "jump_pin && input_levels_i[instruction_i[8:7]]==instruction_i[6]" "jump_pin && input_levels_i[instruction_i[8:7]]" &
mutant jpin_counts_loop "instruction_i[11:10]==0 && loop" "!instruction_i[10] && loop" &
mutant timed_wait_never_ends "(level_match || !runtime_active_i)" "level_match" &
mutant pops_replaces "pop_shift ? {accumulator_q[23:0],pop_data_i}" "pop_shift ? {24'b0,pop_data_i}" & wait
mutant far_jump_ignores_missing_half "jump_far && (second_q || halves_match_i)" "jump_far" &
mutant far_jump_cannot_return "jump_far && (second_q || halves_match_i)" "jump_far && halves_match_i" &
mutant skip_not_announced "away_o=branch_taken || skip" "away_o=branch_taken" & wait
N=$(grep -l "^detected" $OUT/*.result | wc -l)
if [ "$N" -eq 17 ]; then echo "PASS seq-ext-mutation: 17/17 detected"; else echo "FAIL seq-ext-mutation: $N/17 detected"; exit 1; fi
