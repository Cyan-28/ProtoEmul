# Archive

Scripts, file lists, test benches and reports from earlier stages of this project (September to December 2026). Nothing here is
needed to build, test or use the chip. It is kept because the [development notes](../docs/development-notes/) refer to it.

The scripts expect to stand where they were first written, so they do not run from this folder. To run one, check out commit
`379d241`, the last before the move. Some describe hardware that has since changed: for example, `tests/tb_claude_guard.sv`
expects a swap in the same clock as the commit, and it now comes one clock later.

What replaced them:

| Then | Now |
|---|---|
| `flow/run_all.sh`, the formal and mutation scripts in `flow/` | `python formal/prove.py`, and the same with `--faults` |
| `run-*.ps1` and `tests/tb_claude_*.sv` | `bash tests/run_all_chip.sh` |
| `*cmos5l*`, local layout trials | `.github/workflows/gds.yaml` |
