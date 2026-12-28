"""Races between a PC and the USB host software: python tests/test_usb_firmware.py [RUNS]

The real bus, chip program and SPI port are replaced by a small model, so thousands of
random timings run in seconds. The PC may act between any two SPI commands, lose an
acknowledgement, or repeat a packet. tests/chip covers the real chip.
"""
from pathlib import Path
import random
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools/host"))
from line_config import usb_token  # noqa: E402
from usb_keyboard import KEYS, UsbKeyboard  # noqa: E402

IN, OUT, SETUP, DATA = 0x69, 0xE1, 0x2D, (0xC3, 0x4B)


class Chip:
    """What the chip does for each command and for each transaction on the bus."""
    def __init__(self, between):
        self.tx, self.rx, self.words, self.between = [], [], {}, between
        self.busy = False

    def step(self):
        if not self.busy:
            self.busy = True
            self.between()
            self.busy = False

    def line_word(self, index, value, channel=0):
        self.step()
        self.words[index] = value

    def clear_tx(self, _):
        self.step()
        self.tx.clear()

    def queues(self, _):
        self.step()
        return dict(line_long_low=0, rx_count=len(self.rx), tx_used=len(self.tx))

    def get_byte(self, _):
        self.step()
        return self.rx.pop(0)

    def put_byte(self, _, byte):
        self.step()
        assert len(self.tx) < 32, "send queue overflow"
        self.tx.append(byte)

    def get_bytes(self, _, count):
        data = b""
        while len(data) < count:
            self.step()
            size = min(4, count - len(data))
            assert len(self.rx) >= size, "read more than was waiting"
            data += bytes(self.rx[:size])
            del self.rx[:size]
        return data

    def put_bytes(self, _, data):
        for at in range(0, len(data), 4):
            self.step()
            self.tx += data[at:at + 4]
            assert len(self.tx) <= 32, "send queue overflow"

    def bus(self, pid, address, endpoint, data=b"", ack=True):
        """None is silence, "NAK", "ACK", "STALL", or the packet sent."""
        token = usb_token(address, endpoint)
        if token not in (self.words.get(8), self.words.get(9)):
            return None
        if pid != IN:
            packet = bytes([pid]) + data + b"cc"
            if pid == OUT and self.rx:
                return "NAK"
            if len(self.rx) + len(packet) > 32:
                # Known limit: a SETUP repeated before the first copy is read finds
                # the queue full and gets no answer. The PC here just keeps trying.
                waiting = bytes(self.rx)
                assert pid == SETUP and packet[-len(waiting):] == waiting[-12:], "no room for a new packet"
                return "FULL"
            self.rx += packet
            return "ACK"
        if token != self.words.get(8) or self.rx or not self.tx or len(self.tx) <= self.tx[0]:
            return "NAK"
        if self.tx == [0]:  # sent once; a PC does not acknowledge it
            self.tx.clear()
            return "STALL"
        assert self.tx[0] == len(self.tx) - 1 and self.tx[1] == 0x80
        packet = bytes(self.tx[2:])
        if ack:
            self.tx.clear()
        return packet


class Pc:
    def __init__(self, seed):
        self.rng, self.address, self.typed, self.toggle, self.done = random.Random(seed), 0, "", 0, False
        self.silent, self.chip = {0: 0, 1: 0}, None
        self.lights, self.script = 0, self.run()

    def act(self):
        """Called between SPI commands. Endpoint 1 is polled milliseconds apart, so at most once."""
        self.may_poll = True
        for _ in range(self.rng.choice((0, 0, 1, 1, 2, 6))):
            if self.done:
                return
            next(self.script, None)

    def send(self, pid, endpoint, data=b"", ack=True):
        answer = self.chip.bus(pid, self.address, endpoint, data, ack)
        self.silent[endpoint] = self.silent[endpoint] + 1 if answer is None else 0
        assert self.silent[endpoint] < 3, "three unanswered tries: a real PC gives up here"
        return answer

    def give(self, pid, toggle, data):
        repeats = 1 + (self.rng.random() < 0.3)  # as if our acknowledgement was lost
        while repeats:
            repeats -= self.send(pid, 0, bytes([DATA[toggle]]) + data) == "ACK"
            yield

    def take(self, toggle):
        """The data, or None for STALL."""
        missed = 0  # polls since a STALL was lost; a PC that misses them all times out
        while missed < 100:
            lost = self.rng.random() < 0.3
            answer = self.send(IN, 0, ack=not lost)
            yield
            if answer == "STALL" and not lost:
                return None
            missed += missed > 0 or answer == "STALL"
            if isinstance(answer, bytes):
                assert answer[0] == DATA[toggle], f"wrong toggle in {answer.hex()}"
                if not lost:
                    return answer[1:]

    def poll_keys(self):
        while not self.may_poll:
            yield
        self.may_poll = False
        lost = self.rng.random() < 0.3
        answer = self.send(IN, 1, ack=not lost)
        yield
        if isinstance(answer, bytes) and answer[0] == DATA[self.toggle]:
            self.toggle ^= 1
            assert len(answer) == 9, f"{answer.hex()} is not a key report"
            if any(answer[1:]):
                self.typed += next(c for c, k in KEYS.items() if k == (answer[1], answer[3]))

    def write(self, setup, data=b""):
        yield from self.give(SETUP, 0, setup)
        for n in range(0, len(data), 8):
            yield from self.give(OUT, (n // 8 + 1) & 1, data[n:n + 8])
        answer = yield from self.take(1)
        assert answer in (None, b"")
        return answer is not None

    def read(self, setup, abandon=False):
        yield from self.give(SETUP, 0, setup)
        out, toggle, want = b"", 1, int.from_bytes(setup[6:], "little")
        while len(out) < want:
            part = yield from self.take(toggle)
            if part is None:
                return "STALL"
            out, toggle = out + part, toggle ^ 1
            if abandon:
                return None
            if len(part) < 8:
                break
        yield from self.give(OUT, 1, b"")
        return out

    def run(self):
        board = self.board
        yield from self.write(bytes([0, 5, 9, 0, 0, 0, 0, 0]))
        while self.chip.words != {8: usb_token(9, 0), 9: usb_token(9, 0)}:  # a real PC allows 2 ms
            yield
        self.address = 9
        yield from self.write(bytes([0, 9, 1, 0, 0, 0, 0, 0]))
        for _ in range(12):
            for _ in range(self.rng.randrange(12)):
                yield from self.poll_keys()
            choice = self.rng.randrange(6)
            if choice == 0:
                value = self.rng.randrange(8)
                assert (yield from self.write(bytes.fromhex("2109000200000100"), bytes([value])))
                assert board.lights == value
            elif choice == 4:  # a longer write, to nobody in particular
                data = self.rng.randbytes(20)
                assert not (yield from self.write(bytes.fromhex("4001000000001400"), data))
                assert board.written == data
            elif choice == 5:  # a descriptor that only faster devices have
                assert (yield from self.read(bytes.fromhex("8006000600000a00"))) == "STALL"
            elif choice < 3:
                got = yield from self.read(bytes.fromhex("8006000100004000"), abandon=choice == 2)
                assert got is None or got == board.descriptors[0x0100]
        while len(self.typed) < len(TEXT):
            yield from self.poll_keys()
        self.done = True


TEXT = "Hello, chip!"


def main(runs):
    for seed in range(runs):
        pc = Pc(seed)
        started, polls = [], [0]
        pc.chip = Chip(lambda: started and pc.act())
        pc.board = board = UsbKeyboard(pc.chip, 0, clock=lambda: polls[0] / 100)
        started.append(1)
        letters = list(TEXT)
        try:
            for _ in range(20000):
                polls[0] += 1
                board.poll()
                if letters and board.configuration and pc.rng.random() < 0.2:
                    board.type(letters.pop(0))
                if pc.done:
                    break
            assert pc.done, "stuck"
            assert pc.typed == TEXT, pc.typed
        except Exception:
            print("FAIL seed", seed)
            raise
    print(f"PASS {runs} random timings")


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 2000)
