"""Run the formal proofs of the hardware on this chip.

    python formal/prove.py            all of them, one per processor at a time
    python formal/prove.py guard      only those whose name contains "guard"
    python formal/prove.py --list     what there is
    python formal/prove.py --faults   plant a fault in a copy of the hardware; each proof must then fail

Needs sby from the OSS CAD Suite on PATH, or OSSCAD_ROOT set to the suite's folder. Logs go to
build/formal/. A `cover` task shows that the situations a proof talks about can really happen.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parent / "build" / "formal"
LIMIT = 3600    # seconds for one task

# What is proven, how far, and the tasks that do it. "Always" has no time limit.
PROOFS = [
    ("Swap guard: swaps only at SAFE, always answers by the deadline", "always", "guard", ["prove", "cover"]),
    ("Activation: checks the new program, then releases the channel", "always", "pdrsweep", ["act_pdr"]),
    ("", "cover", "blocks", ["act_cover"]),
    ("Image loader: only a complete image with the right CRC is accepted", "always", "pdrsweep", ["ldr_pdr"]),
    ("", "cover", "blocks", ["ldr_cover"]),
    ("Program store at 56 words, as latches: the running bank never changes", "always", "gclk_local",
     ["latch_pdr", "latch_cover"]),
    ("The one-word model that proof uses is exact", "always", "bank_slice", ["latch_prove", "latch_cover"]),
    ("Both channels' stores: a write reaches only the channel addressed", "always", "store",
     ["img_prove", "img_cover", "local_prove", "local_cover"]),
    ("A bank cannot start while its latches are open", "always", "latch_window", ["prove", "cover"]),
    ("Programs that use both banks", "always", "long_program", ["prove", "cover"]),
    ("Selector cells read the same word as plain logic", "always", "wide_select", [""]),
    ("Packet queue: order, undo and commit", "always", "packet_fifo", ["pf_prove", "pf_cover"]),
    ("Long queues, 2 KB each way: every byte comes out once, in order, unchanged", "always", "long_queues",
     ["lq_prove", "lq_cover"]),
    ("Channel link: passes on every byte once, in order, and only into room", "always", "channel_link", ["prove", "cover"]),
    ("Packet sender: the wires carry exactly the bytes and their CRC, for any settings", "always", "line_tx", ["prove", "cover"]),
    ("Packet receiver: every byte and verdict right from the samples on, for any settings", "always", "line_rx", ["prove", "cover"]),
    ("Packet handshake: a program's bytes are never lost, repeated or joined to another packet", "always", "line_unit", ["prove", "cover"]),
    ("Check over single bits: stuffed bits dropped, CRC and long runs right, for any settings", "always", "bit_check", ["prove", "cover"]),
    ("Pin driver: holds pins, never drives an open-drain pin high", "always", "blocks", ["pb_prove", "pb_cover"]),
    ("Bit timer", "always", "divprove", ["div_pdr", "div_cover"]),
    ("Bit counter", "always", "blocks", ["cnt_prove", "cnt_cover"]),
    ("Pin synchroniser", "always", "pdrsweep", ["sync_pdr"]),
    ("", "cover", "blocks", ["sync_cover"]),
    ("Edge detector", "always", "edge", ["edge_pdr", "edge_cover"]),
    ("Instruction fetch at 56 words", "always", "prefetch", ["prove", "cover"]),
    ("Basic instructions with 56 words", "always", "seq", ["seq56_prove", "seq56_cover"]),
    ("All instructions with 56 words", "10 clocks", "seq_ext", ["ext56_bmc", "ext56_cover"]),
    ("A whole channel, small: 1-word program, 2-byte queues, 3-bit timers", "always", "channel",
     ["ch_prove", "ch_cover", "tent_prove", "tent_cover"]),
]

# One wrong change to the hardware for each: file, right text, wrong text, and the proof that must object.
FAULTS = [
    ("pe_safe_drain.v", "assign boundary_valid = quiescent_i && (safe_q || fresh_safe);",
     "assign boundary_valid = quiescent_i;", "guard", "prove"),                      # swaps without SAFE
    ("pe_safe_drain.v", "(remaining_q == 1) && !boundary", "(remaining_q == 0) && !boundary", "guard", "prove"),
    ("pe_activation.v", "resident_valid_i && (resident_tag_i == tag_q)", "resident_valid_i", "pdrsweep", "act_pdr"),
    ("pe_image_loader.v", "count_q<=count_q+1'b1; crc_q<=next_crc;", "count_q<=count_q+1'b1;",
     "pdrsweep", "ldr_pdr"),                                                         # CRC never computed
    ("pe_program_store_local.v", "write_bank_q <= !active_bank_q[write_channel_i];",
     "write_bank_q <= active_bank_q[write_channel_i];", "gclk_local", "latch_pdr"),  # writes the running bank
    ("pe_program_store_local.v", "pending_q[channel] <= write_accept_o && (write_channel_i == channel);",
     "pending_q[channel] <= write_accept_o;", "store", "local_prove"),               # writes both channels
    ("pe_program_store_local.v", "staging_locked_i[channel] && !pending_q[channel];", "staging_locked_i[channel];",
     "latch_window", "prove"),                                                       # swaps while latches are open
    ("pe_packet_fifo.v", "if (push_drop_i) write_q <= shown_q;", "if (push_drop_i) write_q <= write_q;",
     "packet_fifo", "pf_prove"),                                                     # undo does nothing
    ("pe_long_queues.v", "wire give_send = idle_1 && tx_front_room", "wire give_send = tx_front_room",
     "long_queues", "lq_prove"),                                                     # two users of the memory at once
    ("pe_long_queues.v", ".clear_i(tx_restart)", ".clear_i(tx_flush_i)", "long_queues", "lq_prove"),  # stale bytes after a retry
    ("pe_long_queues.v", "if (!counting) rx_shown_q", "if (count_step_q != 1) rx_shown_q", "long_queues", "lq_prove"),
    ("pe_channel_link.v", "space_q <= space_i && !put_o;", "space_q <= space_i;", "channel_link", "prove"),  # stale room
    ("pe_channel_link.v", "!held_q && ready_i", "ready_i", "channel_link", "prove"),   # overwrites a waiting byte
    ("pe_line_tx.v", "wire send_bit = stuff_now || have_data || crc_bit_now;",
     "wire send_bit = have_data || crc_bit_now;", "line_tx", "prove"),                # forgets a stuffed bit after the last one
    ("pe_line_tx.v", "sending && !stuff_now && !(", "sending && !(", "line_tx", "prove"),   # stuffed bits enter the CRC
    ("pe_line_tx.v", "neg_o <= level_q;", "neg_o <= !level_q;", "line_tx", "prove"),  # the pair agrees in half a bit
    ("pe_line_rx.v", "!stuff_error_q && !drop && (", "!stuff_error_q && (", "line_rx", "prove"),  # good without its last stuffed bit
    ("pe_line_rx.v", "seen_q >= 7", "seen_q >= 6", "line_rx", "prove"),              # starts on old bits
    ("pe_line_rx.v", "if (value) stuff_error_q <= 1;", "", "line_rx", "prove"),
    ("pe_line_unit.v", "held_q <= 0; spoiled_q <= !ending_q;", "held_q <= 0; spoiled_q <= 0;", "line_unit", "prove"),   # a tail after a gap
    ("pe_line_unit.v", "assign put_ready_o = run_q && !ending_q && (", "assign put_ready_o = run_q && (", "line_unit", "prove"),
    ("pe_line_unit.v", "&& !spoiled_q && !tx_underrun) begin", "&& !tx_underrun) begin", "line_unit", "prove"),     # more of a packet after its gap
    ("pe_line_unit.v", "ending_q && !held_q && !tx_busy", "ending_q && !held_q", "line_unit", "prove"),             # forgets the end
    ("pe_line_unit.v", "if (done_q) late_q <= 1;", "", "line_unit", "prove"),            # misses a second packet
    ("pe_line_unit.v", "&& !busy_o && !rx_active && !rx_done", "&& !busy_o && !rx_done", "line_unit", "prove"),     # joins halfway
    ("pe_line_unit.v", "run_q && done_q && ok_q && !late_q", "run_q && done_q && ok_q", "line_unit", "prove"),
    ("pe_bit_check.v", "run_q <= 1;", "run_q <= drop_o ? 0 : 1;", "bit_check", "prove"),            # a stuffed bit counts in the next run
    ("pe_pin_bank.v", "assign write_accept_o = !hold_i && write_i;", "assign write_accept_o = write_i;",
     "blocks", "pb_prove"),                                                          # pins move during a swap
    ("pe_pin_bank.v", "(data_i & ~open_drain_i)", "data_i", "blocks", "pb_prove"),   # drives open drain high
    ("pe_div.v", "remaining_q <= reload;", "remaining_q <= reload - 1'b1;", "divprove", "div_pdr"),
    ("pe_cnt.v", "(remaining_q == 1)", "(remaining_q == 2)", "blocks", "cnt_prove"),
    ("pe_input_sync.v", "synced_q<=meta_q;", "synced_q<=asynchronous_i;", "pdrsweep", "sync_pdr"),
    ("pe_edge.v", "~levels_i & previous_q", "~levels_i", "edge", "edge_pdr"),
    ("pe_prefetch.v", "(retire_i && away_i) ? after_away", "away_i ? after_away", "prefetch", "prove"),
    ("prototype/pe_seq_proto.v", "wire in_program=(pc_q<PROGRAM_WORDS);", "wire in_program=1'b1;",
     "seq", "seq56_prove"),                                                          # runs off the end of the program
    ("prototype/pe_seq_proto.v", "return_q<=following;", "return_q<=pc_q;", "seq_ext", "ext56_bmc"),   # comes back to the CALL
    ("pe_prefetch.v", "(!instruction_q[10] || return_far_i)", "!instruction_q[10]", "prefetch", "prove"),  # RET stays in its half
    ("pe_channel.v", "assign pin_write_accept_o=pin_request && instruction_allow;",
     "assign pin_write_accept_o=pin_request;", "channel", "ch_prove"),                 # writes pins during a swap
    ("pe_channel.v", "(fifo_launch && launch_accept_o)", "fifo_launch", "channel", "ch_prove"),   # loses a byte
    ("pe_channel.v", ".quiescent_i(quiescent && !line_busy_i)", ".quiescent_i(quiescent)", "channel", "ch_prove"),
]


def tools():
    env = dict(os.environ)
    root = env.get("OSSCAD_ROOT")
    if root:
        env["PATH"] = os.pathsep.join([str(pathlib.Path(root, "bin")), str(pathlib.Path(root, "lib")), env["PATH"]])
        env.setdefault("PYTHON_EXECUTABLE", str(pathlib.Path(root, "lib", "python3.exe")) if os.name == "nt" else "python3")
    sby = shutil.which("sby", path=env["PATH"])
    if not sby:
        sys.exit("sby is not on PATH. Install the OSS CAD Suite and set OSSCAD_ROOT to its folder.")
    return sby, env


def run(sby, env, name, task, here=HERE, out=OUT):
    """Run one task. Returns PASS, FAIL or another word from sby, and the seconds it took."""
    label = f"{name}_{task}" if task else name
    work = out / label
    shutil.rmtree(work, ignore_errors=True)
    start = time.time()
    try:
        done = subprocess.run([sby, "-f", "-d", str(work), f"{name}.sby", *([task] if task else [])], cwd=here, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=LIMIT)
        text = done.stdout
        found = re.search(r"DONE \((\w+), rc=(\d+)\)", text)
        result = found[1] if found else "NO RESULT"
        if (result == "PASS") != (done.returncode == 0):
            result = "NO RESULT"
        # The solver found a counterexample, and sby then stumbled while writing it out.
        if result == "ERROR" and re.search(r"summary: engine_0 .* returned FAIL", text):
            result = "FAIL"
    except subprocess.TimeoutExpired as slow:
        text, result = str(slow.stdout), "TOO SLOW"
    (out / f"{label}.log").write_text(text, encoding="utf-8")
    return result, time.time() - start


def planted(sby, env, number, fault):
    """Copy the hardware, spoil it, and see that the proof fails."""
    file, right, wrong, name, task = fault
    copy = OUT / "faults" / str(number)
    shutil.rmtree(copy, ignore_errors=True)
    shutil.copytree(HERE.parent / "src", copy / "src", ignore=shutil.ignore_patterns("bench", "demo", "fpga"))
    shutil.copytree(HERE, copy / "formal", ignore=shutil.ignore_patterns("*_*/", "__pycache__"))
    path = copy / "src" / file
    text = path.read_text(encoding="utf-8")
    if text.count(right) != 1:
        return "NOT PLANTED", 0
    path.write_text(text.replace(right, wrong), encoding="utf-8")
    return run(sby, env, name, task, copy / "formal", copy)


def main_faults(words):
    sby, env = tools()
    missed = 0
    chosen = [(n, f) for n, f in enumerate(FAULTS) if not words or any(w in f"{f[3]}_{f[4]}" for w in words)]
    with ThreadPoolExecutor(int(env.get("JOBS", os.cpu_count() or 2))) as pool:
        jobs = {pool.submit(planted, sby, env, n, f): f for n, f in chosen}
        for job in as_completed(jobs):
            file, right, wrong, name, task = jobs[job]
            result, seconds = job.result()
            caught = result in ("FAIL", "UNKNOWN")    # UNKNOWN: the proof by induction no longer goes through
            missed += not caught
            print(f"{'caught' if caught else 'MISSED ' + result:9} {seconds:5.0f} s  {name + ' ' + task:26} {file}: {wrong}", flush=True)
    print(f"{len(chosen) - missed} of {len(chosen)} planted faults caught.")
    return missed != 0


def main():
    words = [a for a in sys.argv[1:] if not a.startswith("-")]
    if "--faults" in sys.argv:
        return main_faults(words)
    chosen, what = [], ""
    for claim, extent, name, tasks in PROOFS:
        what = claim or what
        for task in tasks:
            if not words or any(w in f"{name}_{task}" for w in words):
                chosen.append((name, task, what, "cover" if "cover" in task else extent))
    if "--list" in sys.argv:
        for name, task, claim, extent in chosen:
            print(f"{name + ' ' + task:26} {extent:10} {claim}")
        return 0
    if not chosen:
        sys.exit("No proof has that name; try --list.")
    sby, env = tools()
    OUT.mkdir(parents=True, exist_ok=True)
    bad = 0
    with ThreadPoolExecutor(int(env.get("JOBS", os.cpu_count() or 2))) as pool:
        jobs = {pool.submit(run, sby, env, name, task): (name, task, claim, extent) for name, task, claim, extent in chosen}
        for job in as_completed(jobs):
            name, task, claim, extent = jobs[job]
            result, seconds = job.result()
            bad += result != "PASS"
            print(f"{result:9} {seconds:5.0f} s  {name + ' ' + task:26} {extent:10} {claim}", flush=True)
    print(f"{len(chosen) - bad} of {len(chosen)} passed. Logs: {OUT}")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
