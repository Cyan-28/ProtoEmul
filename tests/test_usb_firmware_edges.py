"""Control transfers the race test leaves out: python tests/test_usb_firmware_edges.py

Uses the same chip model as test_usb_firmware.py. Prints every case and fails if any is wrong.
"""
import sys

from test_usb_firmware import DATA, IN, OUT, SETUP, Chip
from usb_keyboard import UsbKeyboard


class Bench:
    def __init__(self):
        self.now = 0.0
        self.chip = Chip(lambda: None)
        self.board = UsbKeyboard(self.chip, 0, clock=lambda: self.now)

    def poll(self, times=4):
        for _ in range(times):
            self.board.poll()

    def ask(self, pid, data=b"", address=0):
        answer = self.chip.bus(pid, address, 0, data)
        self.poll()
        return answer

    def setup(self, text):
        assert self.ask(SETUP, bytes([DATA[0]]) + bytes.fromhex(text)) == "ACK"


def zero_length_read():
    """USB 2.0, 8.5.3 and 9.3.5: with wLength 0 there is no data stage, and the status
    stage is an empty DATA1 packet to the PC whatever the direction bit says."""
    b = Bench()
    b.setup("8000000000000000")
    answer = b.ask(IN)
    return answer == bytes([DATA[1]]), answer


def reset_after_new_setup():
    """A reset noticed only after the PC has sent its next SETUP. That SETUP was
    acknowledged, so it must be answered, not thrown away with the old ones."""
    b = Bench()
    real, flag = b.chip.queues, [1]
    b.chip.queues = lambda ch: real(ch) | {"line_long_low": flag[0]}
    write = b.chip.line_word

    def line_word(index, value, channel=0):
        write(index, value)
        if index == 10 and value & 4:
            flag[0] = 0
    b.chip.line_word = line_word
    b.setup("8006000100000800")
    answer = b.ask(IN)
    return isinstance(answer, bytes) and len(answer) == 9, answer


def early_status():
    """USB 2.0, 8.5.3.3: the PC may end a read early by going to the status stage."""
    b = Bench()
    b.setup("8006000100001200")
    assert len(b.ask(IN)) == 9
    assert b.ask(OUT, bytes([DATA[1]])) == "ACK"
    b.setup("8006000100000800")
    answer = b.ask(IN)
    return isinstance(answer, bytes) and answer[0] == DATA[1] and len(answer) == 9, answer


def repeated_setup_behind_status():
    """The PC lost our ACK and sent its SETUP again, with the packet before it still unread.
    All three fit in the queue, and each must be read at its own length."""
    b = Bench()
    b.setup("8006000100000800")
    assert len(b.ask(IN)) == 9
    chip = b.chip
    assert chip.bus(OUT, 0, 0, bytes([DATA[1]])) == "ACK"
    again = bytes([DATA[0]]) + bytes.fromhex("8006000100001200")
    answers = [chip.bus(SETUP, 0, 0, again) for _ in range(2)]
    b.poll(8)
    lengths = [len(p) for p in b.board.log[1:]]
    first = b.ask(IN)
    good = answers == ["ACK", "ACK"] and lengths == [4, 12, 12] and isinstance(first, bytes) and len(first) == 9 and first[0] == DATA[1]
    return good, (answers, lengths, first)


def exact_multiple():
    b = Bench()
    b.setup("8006000100001000")
    sizes = [len(b.ask(IN)) for _ in range(2)]
    return sizes == [9, 9] and b.ask(IN) == "NAK", sizes


wrong = 0
for case in (zero_length_read, reset_after_new_setup, early_status, exact_multiple,
             repeated_setup_behind_status):
    good, seen = case()
    wrong += not good
    print("PASS" if good else "FAIL", case.__name__, seen)
sys.exit(bool(wrong))
