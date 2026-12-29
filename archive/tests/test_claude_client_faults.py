"""Independently exercise the REAL SpiClient against RTL under transport faults.

WHY THIS EXISTS
---------------
GPT's SPI client-to-RTL handoff asks for exactly this: "Claude should independently
exercise the real client with bad framing, delayed responses, additional swap/timeout
phases and peer traffic, retaining its existing tests." Their runner demonstrates the
happy path plus one rejection and one transport failure. This attacks the client's
FAILURE contract systematically.

WHAT IS INDEPENDENT ABOUT IT
----------------------------
Nothing under tools/host/ or src/bench/ is modified or reimplemented. The real
SpiClient, the real Request/Response codec and the real pin-level Icarus bridge all run
unchanged. Faults are injected at the ONE seam the client exposes: it takes its 17-byte
transport as a callable, so a proxy sits between the client and the simulator and
corrupts what comes back. The client cannot tell the difference between that and a
misbehaving device.

THE CONTRACT BEING CHECKED
--------------------------
From tools/host/spi_client.py and its docstring, "nothing is retried", plus
spi_host.py's "Require the full exchange and matching identifier/opcode; never retry":

  CF1  every fault class yields OutcomeUnknown, never a silent success and never some
       other exception escaping to the caller;
  CF2  the transport is invoked EXACTLY ONCE per command, so the client never retries an
       operation whose outcome it cannot establish. This is the property that matters on
       real hardware: a blind retry of a command that may already have been applied is
       how you get two swaps instead of one;
  CF3  the sequence number still advances across a failed command, so a late response to
       the dead command cannot be mistaken for the answer to the next one;
  CF4  wait_active bounds its own polling and raises TimeoutError after exactly
       max_polls status reads rather than hanging;
  CF5  peer traffic is undisturbed: faults aimed at one channel do not perturb the other
       channel's byte stream, which is checked against the UART decode on the wire;
  CF6  the link recovers, so a clean command after a fault succeeds.

NEGATIVE CONTROL, WHICH IS NOT OPTIONAL
---------------------------------------
Every fault case is run twice: once with the proxy passing through, which MUST succeed,
and once with the corruption applied, which MUST raise. Without the pass-through arm
this test would "detect" failures that were going to happen anyway, which is the exact
mistake an earlier SPI test of mine made when it passed while double-pushing every byte.

Run via flow/client_fault_test.sh, which compiles the bridge first.
"""
import argparse
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools/host'))
sys.path.insert(0, str(ROOT / 'tools/assembler'))

from proto_asm import make_image                      # noqa: E402
from spi_client import SpiClient, OutcomeUnknown      # noqa: E402
from spi_host import Op, Result                       # noqa: E402
from spi_sim import SimSpi                            # noqa: E402

RESP = 9          # the response packet starts at byte 9 of the 17-byte exchange
MARKER = 0x5a


class FaultProxy:
    """Sits between the real client and the real simulator.

    Pass-through by default. `arm(mode, op=None)` makes the NEXT exchange faulty, and
    only that one, so the link state the client sees is otherwise exactly what the RTL
    produced. Counting calls is what proves the client does not retry.
    """

    def __init__(self, inner):
        self.inner = inner
        self.calls = 0
        self.mode = None
        self.only_op = None
        self.sticky = False

    def arm(self, mode, *, op=None, sticky=False):
        self.mode, self.only_op, self.sticky = mode, op, sticky
        self.calls = 0

    # Capture and replay, for the sequence-wrap characterisation. 'capture' passes the
    # real response through and keeps a copy; 'replay' substitutes that copy, which is
    # exactly what a device answering an old command arbitrarily late would produce.
    captured = None

    def capture_next(self, op):
        self.arm('capture', op=op)

    def replay_captured(self, op):
        self.arm('replay', op=op)

    def disarm(self):
        self.mode, self.only_op, self.sticky = None, None, False

    def __call__(self, frame):
        self.calls += 1
        mode, op = self.mode, frame[2]
        applies = mode is not None and (self.only_op is None or op == self.only_op)
        if not self.sticky and applies:
            self.mode = None            # one-shot: fire once, then behave
        if applies and mode == 'transport':
            # The simulator is never consulted: this models a dead or wedged link, where
            # the host genuinely cannot know whether the device acted.
            raise IOError('injected transport failure')
        if applies and mode == 'replay':
            # Do not consult the simulator: a late answer to a dead command carries no
            # fresh exchange with the device.
            return bytes(self.captured)
        data = bytearray(self.inner(frame))
        if not applies:
            return bytes(data)
        if mode == 'capture':
            self.captured = bytes(data)
            return bytes(data)
        if mode == 'marker':
            data[RESP + 0] ^= 0xff                      # response identifier destroyed
        elif mode == 'sequence':
            data[RESP + 1] = (data[RESP + 1] + 1) & 0xff   # answer to a different command
        elif mode == 'operation':
            data[RESP + 3] = (data[RESP + 3] + 1) & 0xff   # answer to a different opcode
        elif mode == 'result_code':
            data[RESP + 2] = 7                          # not a defined Result
        elif mode == 'payload_on_failure':
            data[RESP + 2] = int(Result.REJECTED)       # a rejection carrying a payload
            data[RESP + 4:RESP + 8] = (1).to_bytes(4, 'big')
        elif mode == 'reserved_payload':
            data[RESP + 2] = int(Result.OK)             # OK with bits it may not set
            data[RESP + 4:RESP + 8] = (0xffffffff).to_bytes(4, 'big')
        elif mode == 'truncated':
            return bytes(data[:16])                     # short frame
        elif mode == 'status_idle':
            data[RESP + 2] = int(Result.OK)             # well-formed, but never active
            data[RESP + 4:RESP + 8] = (0).to_bytes(4, 'big')
        else:
            raise AssertionError('unknown fault mode ' + repr(mode))
        return bytes(data)


class Checks:
    def __init__(self):
        self.passed, self.failed, self.lines = 0, 0, []

    def ok(self, cond, what):
        if cond:
            self.passed += 1
            self.lines.append('  pass  ' + what)
        else:
            self.failed += 1
            self.lines.append('  FAIL  ' + what)
        return cond


def bring_up(client, transport, uart, channel, period, tag):
    """The same release/upload/commit/activate sequence the lead's demo uses."""
    transport.monitor_uart(channel, period)
    client.control(channel)
    source, _, used = make_image(uart, 32, channel, 1, tag, period)
    assert used == 12, used
    image = client.upload(source)
    client.commit(channel, 32)
    client.wait_active(channel, image['bank'], image['tag'])
    client.control(channel, enabled=True)
    return image


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--runtime', type=Path, required=True)
    parser.add_argument('--simulation', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    env = os.environ.copy()
    if os.name == 'nt':
        # The Windows Icarus build must not load the OSS suite's incompatible DLLs.
        env['PATH'] = (str(args.runtime.resolve().parent) + ';C:/msys64/ucrt64/bin;'
                       + os.environ.get('SystemRoot', 'C:/Windows') + '/System32')

    uart = (ROOT / 'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    c = Checks()

    with SimSpi(args.runtime, args.simulation, env=env, log=args.out / 'wire.log') as transport:
        proxy = FaultProxy(transport.exchange)
        client = SpiClient(proxy, depth=transport.depth)
        c.ok(transport.depth == 32 and transport.latches == 1,
             'bridge reports depth 32 with latch storage')

        bring_up(client, transport, uart, 0, 80, 0x710)
        bring_up(client, transport, uart, 1, 91, 0x711)
        expected = []

        # ---- CF5 baseline: peer traffic with no faults at all ----
        for value in (0x11, 0x22):
            client.put_byte(1, value)
            expected.append((1, value, 91))
        transport.advance(3000)
        c.ok(transport.events == expected, 'peer channel 1 streams cleanly before any fault')

        # ---- CF1, CF2, CF3: every fault class, each with its pass-through control ----
        faults = ('transport', 'marker', 'sequence', 'operation', 'result_code',
                  'payload_on_failure', 'reserved_payload', 'truncated')
        for mode in faults:
            # control arm: the identical command with the proxy passing through
            proxy.disarm()
            try:
                client.basic_status(0)
                clean = True
            except Exception as exc:                      # noqa: BLE001
                clean, clean_exc = False, exc
            c.ok(clean, 'control for %-18s a clean STATUS succeeds' % (mode + ':'))

            seq_before = client.sequence
            proxy.arm(mode, op=int(Op.STATUS))
            raised = None
            try:
                client.basic_status(0)
            except OutcomeUnknown as exc:
                raised = exc
            except Exception as exc:                      # noqa: BLE001
                raised = exc
            c.ok(isinstance(raised, OutcomeUnknown),
                 'CF1 %-18s yields OutcomeUnknown (got %s)'
                 % (mode + ':', type(raised).__name__ if raised else 'no exception'))
            c.ok(proxy.calls == 1,
                 'CF2 %-18s transport invoked exactly once, no retry (calls=%d)'
                 % (mode + ':', proxy.calls))
            c.ok(client.sequence == ((seq_before + 1) & 0xff),
                 'CF3 %-18s sequence advanced across the failure' % (mode + ':'))

        # ---- CF6: the link recovers after the whole fault series ----
        proxy.disarm()
        try:
            st = client.basic_status(0)
            recovered = isinstance(st, dict)
        except Exception:                                 # noqa: BLE001
            recovered = False
        c.ok(recovered, 'CF6 a clean command succeeds after the fault series')

        # ---- CF4: wait_active bounds its own polling ----
        proxy.arm('status_idle', op=int(Op.STATUS), sticky=True)
        polls = 7
        timed_out = False
        try:
            client.wait_active(0, 0, 0x710, max_polls=polls)
        except TimeoutError:
            timed_out = True
        except Exception:                                 # noqa: BLE001
            timed_out = False
        calls = proxy.calls
        proxy.disarm()
        c.ok(timed_out, 'CF4 wait_active raises TimeoutError rather than hanging')
        c.ok(calls == polls,
             'CF4 wait_active polled exactly max_polls times (%d of %d)' % (calls, polls))

        # ---- CF5: peer traffic survived every fault aimed at channel 0 ----
        for value in (0x33, 0x44):
            client.put_byte(1, value)
            expected.append((1, value, 91))
        transport.advance(3000)
        c.ok(transport.events == expected,
             'CF5 peer channel 1 byte stream undisturbed by channel 0 faults')

        # ---- CF6 again, on the faulted channel itself ----
        client.put_byte(0, 0x55)
        expected.append((0, 0x55, 80))
        transport.advance(3000)
        c.ok(transport.events == expected,
             'CF6 the faulted channel 0 still transmits after recovery')

        # ---- CF7: how wide is the correlation window, exactly? ----
        # The lead's handoff makes the point that matters here: "The host sequence is
        # eight bits; advancement alone does not prove arbitrarily late responses cannot
        # alias after wrap." CF3 above only shows the counter moves. This measures the
        # window instead of arguing about it.
        #
        # A response is correlated by marker, sequence byte and opcode. So a captured
        # response replayed as the answer to the NEXT command must be rejected, because
        # the sequence byte has moved on; and the same frame replayed exactly 256
        # commands later cannot be distinguished from a fresh one, because an eight-bit
        # counter has returned to the same value and every other field still matches.
        # Both halves are asserted. This is a characterisation of the protocol, not a
        # defect in the client: no eight-bit correlator can do better, and the mitigation
        # belongs to the adapter, which the handoff already requires to bound its own
        # I/O wait.
        proxy.disarm()
        proxy.capture_next(int(Op.STATUS))
        client.basic_status(0)
        captured_at = (client.sequence - 1) & 0xff
        c.ok(proxy.captured is not None and len(proxy.captured) == 17,
             'CF7 a valid STATUS response was captured for replay')

        # Replayed one command later: the sequence byte no longer matches.
        proxy.replay_captured(int(Op.STATUS))
        near = None
        try:
            client.basic_status(0)
        except Exception as exc:                          # noqa: BLE001
            near = exc
        c.ok(isinstance(near, OutcomeUnknown),
             'CF7 a stale response one command later is REJECTED (got %s)'
             % (type(near).__name__ if near else 'accepted'))

        # Walk the counter back round to the captured value. Driven off the client's own
        # sequence rather than a hardcoded 255, so it cannot silently drift.
        proxy.disarm()
        steps = 0
        while client.sequence != captured_at and steps < 300:
            client.basic_status(0)
            steps += 1
        c.ok(client.sequence == captured_at,
             'CF7 the sequence returned to its captured value after %d filler commands'
             % steps)
        # The counter is 8 bits, so it returns to a value after exactly 256 increments.
        # Three things incremented it since the captured command: the captured command
        # itself, the rejected replay attempt, and the filler. Asserting that identity
        # rather than a bare 255 keeps the arithmetic visible -- an earlier version of
        # this check expected 255 and failed, because it forgot that the rejected attempt
        # also consumes a sequence number.
        increments = 1 + 1 + steps
        c.ok(increments == 256,
             'CF7 capture + rejected attempt + %d filler = %d increments, i.e. an 8-bit'
             ' counter' % (steps, increments))

        proxy.replay_captured(int(Op.STATUS))
        wrapped, accepted = None, False
        try:
            client.basic_status(0)
            accepted = True
        except Exception as exc:                          # noqa: BLE001
            wrapped = exc
        proxy.disarm()
        c.ok(accepted,
             'CF7 the SAME stale response 256 commands later is ACCEPTED, so the'
             ' correlation window is exactly 256 commands wide (got %s)'
             % ('accepted' if accepted else type(wrapped).__name__))

        # ---- control for CF5: the wire comparison must be able to DISAGREE ----
        # Without this, "events == expected" could be passing because the decode never
        # populates, or because the comparison is trivially true. Both of those would
        # make every CF5 check above vacuous. A deliberately wrong expectation, differing
        # from the real stream only in the last byte's value, must NOT match.
        wrong = list(expected)
        wrong[-1] = (wrong[-1][0], wrong[-1][1] ^ 0xff, wrong[-1][2])
        c.ok(transport.events != wrong,
             'control for CF5: a deliberately wrong expected stream does NOT match')
        c.ok(len(transport.events) == len(expected) and len(expected) > 0,
             'control for CF5: the UART decode actually populated (%d frames)'
             % len(transport.events))

    (args.out / 'client-faults.json').write_text(json.dumps(
        {'passed': c.passed, 'failed': c.failed, 'checks': c.lines}, indent=2),
        encoding='utf-8')
    print('\n'.join(c.lines))
    print()
    if c.failed:
        print('FAIL claude-client-faults: %d of %d checks failed'
              % (c.failed, c.passed + c.failed))
        return 1
    print('PASS claude-client-faults: %d checks, 8 fault classes each with a'
          ' pass-through control, no retry on any of them' % c.passed)
    return 0


if __name__ == '__main__':
    sys.exit(main())
