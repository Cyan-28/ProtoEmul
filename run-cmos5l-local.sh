#!/usr/bin/env bash
# Run inside the pinned LibreLane container with this workspace at /work.
# Usage: bash /work/run-cmos5l-local.sh template|full-chip
set -euo pipefail
case "${1:-}" in template|full-chip) variant="$1";; *) echo 'Need template or full-chip' >&2; exit 2;; esac
base=/work/build/cmos5l-preflight
export PDK_ROOT="${CMOS5L_PDK_ROOT:-$base/pdk}"
export PDK=ihp-sg13cmos5l
export CI=1
cd "$base/$variant"
# Preserve completed or failed attempts; each invocation gets a distinct run.
run_tag="local_$(date -u +%Y%m%dT%H%M%SZ)"
# Invoke the same LibreLane CLI as tt_tool, already inside its pinned container.
# This avoids nested Docker and GitHub metadata queries for the local source snapshot.
python -m librelane --pdk-root "$PDK_ROOT" --pdk "$PDK" --manual-pdk \
    --jobs 4 --run-tag "$run_tag" --hide-progress-bar src/config_merged.json
