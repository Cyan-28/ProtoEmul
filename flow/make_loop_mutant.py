"""Build the negative-control mutant for flow/structural_check.sh.

Re-introduces the exact defect recorded in docs/development-notes/gpt-uart-tx-handoff.md: driving the
queue abort from the COMBINATIONAL timeout_event instead of the REGISTERED error_o,
which closes a loop timeout -> queue abort -> program readiness -> launch_request.

Writes build/mut/loop/pe_uart_tx_demo.v. Production RTL is never modified.
Exits nonzero if the anchor is absent or the output is identical to the source, so
a stale or unmodified file can never be mistaken for a fresh mutant.
"""
import io
import os
import sys

SRC = "src/demo/pe_uart_tx_demo.v"
DST = "build/mut/loop/pe_uart_tx_demo.v"
OLD = ".activation_abort_i(error_o || (held_o && activation_failed_i))"
NEW = ".activation_abort_i(timeout_event || (held_o && activation_failed_i))"

src = io.open(SRC, encoding="utf-8").read()
if src.count(OLD) != 1:
    sys.exit(
        "negative control cannot be built: expected exactly one occurrence of the "
        "corrected abort wiring in %s, found %d. The wiring may have been changed "
        "upstream; update flow/make_loop_mutant.py." % (SRC, src.count(OLD))
    )

mutated = src.replace(OLD, NEW)
if mutated == src:
    sys.exit("negative control cannot be built: mutation produced no change")

os.makedirs(os.path.dirname(DST), exist_ok=True)
io.open(DST, "w", encoding="utf-8", newline="\n").write(mutated)
print("negative control written to %s" % DST)
