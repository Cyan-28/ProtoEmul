"""LIN 2.x host side for programs/lin_responder.asm and lin_commander.asm."""

SENT, FAILED = 1, 0     # not valid protected identifiers, so they cannot be mistaken for one


def settings(clock_hz, bit_rate):
    """Period and first delay. A sent bit takes two first delays and 10 or 11 clocks of instructions."""
    period = round(clock_hz / bit_rate)
    if not 100 <= period <= 65535:
        raise ValueError("the bit rate does not suit the clock")
    return dict(period=period, first_delay=(period - 10) // 2)


def protect(identifier):
    """The protected identifier: two parity bits above the six of the identifier."""
    if not 0 <= identifier <= 63:
        raise ValueError("an identifier is 0..63")
    bit = [identifier >> n & 1 for n in range(6)]
    return identifier | (bit[0] ^ bit[1] ^ bit[2] ^ bit[4]) << 6 | (1 ^ bit[1] ^ bit[3] ^ bit[4] ^ bit[5]) << 7


def checksum(data, pid=None):
    """Classic, or enhanced if the PID is given. Identifiers 60 and 61 are always classic."""
    total = sum(data) + (0 if pid is None or pid & 63 in (60, 61) else pid)
    while total > 255:
        total = (total & 255) + (total >> 8)
    return total ^ 255


def body(pid, data, classic=False):
    if not 1 <= len(data) <= 8:
        raise ValueError("a frame has 1 to 8 data bytes")
    return bytes([*data, checksum(data, None if classic else pid)])


def responder_program(text, length):
    """The program source for a node that receives frames of `length` data bytes."""
    if not 1 <= length <= 8:
        raise ValueError("a frame has 1 to 8 data bytes")
    if text.count("SETLOOP TAKE") != 1:
        raise ValueError("not the responder program")
    return text.replace("SETLOOP TAKE", f"SETLOOP {length + 1}")


def set_identifiers(client, channel, answer=None, receive=None):
    """The PIDs to answer and to receive. They can change while the program runs."""
    for index, pid in ((8, answer), (9, receive)):
        client.line_word(index, 0 if pid is None else 0x100 | pid, channel)


def answer(pid, data, classic=False):
    """Bytes to queue for the responder's next answer."""
    part = body(pid, data, classic)
    return bytes([len(part)]) + part


def command_send(pid, data, classic=False):
    part = bytes([0x55, pid]) + body(pid, data, classic)
    return bytes([len(part) + 2, len(part)]) + part + b"\0"


def command_receive(pid, length):
    return bytes([4, 2, 0x55, pid, length + 1])


def good(pid, received, classic=False):
    """Whether data and checksum, as received, belong together."""
    return received[-1] == checksum(received[:-1], None if classic else pid)


def replace(client, images, *, tries=1000):
    """Swap in another program at a frame boundary.

    The longest deadline, 65535 clocks, is shorter than a LIN frame, so a swap that finds no
    safe point is cancelled, which disturbs nothing, and asked for again.
    """
    from spi_client import SwapCancelled
    first = images[0]
    client.upload(first, begin_tries=tries)
    for cancelled in range(tries):
        client.commit(first["channel"], 65535, enable=True, keep=True)
        try:
            client.wait_active(first["channel"], first["bank"], first["tag"], max_polls=1000)
            break
        except SwapCancelled:
            continue
    else:
        raise TimeoutError("the bus was never quiet")
    for second in images[1:]:
        client.upload(second)
    return cancelled
