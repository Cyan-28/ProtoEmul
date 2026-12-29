#!/bin/bash
# Each planted bug must fail formal/long_program_fv.sv. Only a named failed assertion counts.
# Production RTL is only read. Run from the repository root after: . flow/env.sh
OUT=build/longmut; mkdir -p $OUT; rm -f $OUT/*.result
mutant() { # name, file, exact old text, new text
  D=$OUT/$1; rm -rf "$D"; mkdir -p "$D"
  cp formal/long_program_fv.sv src/pe_program_bank.v src/pe_program_store_local.v src/pe_image_loader.v "$D/"
  sed "s|\.\./src/||" formal/long_program.sby > "$D/m.sby"
  python - "$D/$2" "$3" "$4" <<'P' || { echo "ERROR $1: pattern not found once" | tee "$D.result"; return; }
import sys
text = open(sys.argv[1], encoding="utf-8").read()
if text.count(sys.argv[2]) != 1: sys.exit(1)
open(sys.argv[1], "w", encoding="utf-8").write(text.replace(sys.argv[2], sys.argv[3]))
P
  ( cd "$D" && sby.exe -f m.sby prove > log 2>&1 )
  HIT=$(grep -oE "failed assertion long_program_fv\.[a-z_]+" "$D/log" | head -1)
  if [ -n "$HIT" ]; then echo "detected $1: $HIT"; else echo "MISSED $1"; fi | tee "$D.result"
}
mutant loads_over_running_half pe_image_loader.v "wire available = unlocked && !second_running_i;" "wire available = unlocked;" &
mutant tags_not_compared pe_image_loader.v "(&valid_q) && tag_0_q == tag_1_q" "(&valid_q)" &
mutant half_loaded_accepted pe_image_loader.v "assign halves_match_o = (&valid_q) &&" "assign halves_match_o =" &
mutant reload_keeps_old_half_valid pe_image_loader.v "valid_q[command_bank_i]<=0;" "" & wait
N=$(grep -l "^detected" $OUT/*.result | wc -l)
if [ "$N" -eq 4 ]; then echo "PASS long-program-mutation: 4/4 detected"; else echo "FAIL long-program-mutation: $N/4 detected"; exit 1; fi
