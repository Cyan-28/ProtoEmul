"""Record a test's wires and let sigrok, a logic analyser program we did not write, decode them.

python tests/decode.py NAME      needs sigrok-cli, so it runs on Linux (GitHub Actions)
python tests/decode.py ethernet  needs tshark, the command line form of Wireshark
python tests/decode.py --list    the names, as JSON

The expected values come from what each test sends, not from sigrok's output.
"""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
AT60 = {"USB_CLOCK_HZ": "60000000"}
FULL = {**AT60, "USB_SPEED": "full", "ETH_CLOCK_HZ": "60000000"}
SPI = {1: "00 FF A5 3C", 2: "81 7E 55 C3", 3: "01 80 96 F0"}        # what the chip sends in each mode
REPLY = "9D 62 01 80".split()


def usb(speed):
    """The device descriptor in three packets, as the test's host asks for it."""
    return (f"usb_signalling:dp=p0:dm=p1:signalling={speed}-speed,usb_packet", r"^usb_packet.*\[", False, [
        "DATA0 [ 80 06 00 01 00 00 40 00 ]", "DATA1 [ 12 01 10 01 00 00 00 08 ]",
        "DATA0 [ 09 12 01 00 00 01 01 02 ]", "DATA1 [ 00 01 ]"], "(?i)invalid|crc.*error")


# Name: test module, test, environment, nanoseconds per sample,
#       (sigrok decoders, lines to look at, must they be consecutive, what to expect, what must not appear)
CASES = {
    "uart": ("demo_live_swap", "-", AT60, 100, (
        "uart:rx=p0:baudrate=11521", r": [0-9A-F]{2}$", True,
        [f"{byte:02X}" for byte in b"still going fine"], "error")),
    # sigrok prints each byte twice, reply first: as data, then as a transfer.
    # The very last transfer is missing, because the recording ends first.
    **{f"spi{mode}": ("test_spi_modes", "modes_1_2_3", {}, 10, (
        f"spi:clk=p5:mosi=p4:miso=p6:cs=p7:cpol={mode >> 1}:cpha={mode & 1}", r": [0-9A-F]{2}$", True,
        [value for pair in zip(REPLY, SPI[mode].split()) for value in pair * 2][:-2], None)) for mode in (1, 2, 3)},
    "i2c": ("test_i2c_speed", "name=fast.edges=slow", AT60, 10, (
        "i2c:scl=p5:sda=p4", r": (Start|Stop|ACK|NACK|Address|Data)", True,
        ["Start", "Address write: 50", "ACK", "Data write: 12", "ACK", "Data write: ED", "ACK", "Stop"], None)),
    "i2c-target": ("test_i2c_target", "transfers.name=fast.late=False", {}, 10, (
        "i2c:scl=p5:sda=p4", r": (Start|Stop|ACK|NACK|Address|Data)", True,
        ["Start", "Address write: 42", "ACK", "Data write: C3", "ACK", "Start repeat", "Address read: 42", "ACK",
         "Data read: 7E", "NACK", "Start repeat", "Address write: 42", "ACK", "Data write: 3C", "ACK", "Stop"], None)),
    "jtag": ("test_jtag", "reads_idcode", AT60, 10, (
        "jtag:tdi=p4:tck=p5:tdo=p6:tms=p7", r"T(DI|DO): ", False,
        ["(0xdeadbeef), 32 bits", "(0x149511c3), 32 bits", "(0xa), 5 bits", "(0x0), 37 bits", "(0x15a5a3c3c9), 37 bits",
         "(0x1f), 5 bits", "(0x59), 7 bits", "(0x32), 7 bits"], None)),
    # sigrok reads the target on falling clock edges, so the target must be quicker than in the usual test.
    "swd": ("test_swd", "debug_port", {**AT60, "SWD_DELAY": "10"}, 4, (
        "swd:swdio=p4:swclk=p5", "", False,
        ["JTAG->SWD", "LINERESET", "IDCODE", "OK", "0x2ba01477", "W CTRL/STAT", "OK", "0x50000001", "R CTRL/STAT", "OK",
         "0x50000001", "R CTRL/STAT", "WAIT", "R AP0", "FAULT", "W SELECT", "OK", "IDCODE", "OK", "0x2ba01477"], "ERROR")),
    # sigrok follows the keyboard's bytes only, so what comes after the first command to it is not checked.
    "ps2": ("test_ps2", "keyboard", AT60, 100, (
        "ps2:data=p4:clk=p5", r"Data:|Parity", True,
        ["Data: 1c", "Parity OK", "Data: f0", "Parity OK", "Data: 1c", "Parity OK"], None)),
    "mdio": ("test_mdio", "phy_registers", AT60, 10, (
        "mdio:mdio=p4:mdc=p5", r": (READ|WRITE): ", False,
        ["READ:  0141 PHYAD: 21 REGAD: 02", "READ:  0DD1 PHYAD: 21 REGAD: 03", "READ:  FFFF PHYAD: 20 REGAD: 02 ERROR",
         "WRITE: A5C3 PHYAD: 21 REGAD: 04", "READ:  A5C3 PHYAD: 21 REGAD: 04"], None)),
    "onewire": ("test_onewire", "thermometer", AT60, 100, (
        "onewire_link:owr=p4,onewire_network", r"^onewire_network", True,
        ["Reset/presence: true", "ROM command: 0x33 'Read ROM'", "ROM: 0x0500e5d4c3b2a128"], None)),
    "ws2812": ("test_ws2812", "full_colour", AT60, 10, (
        "rgb_led_ws281x:din=p4", ": #", True, ["#ff0081", "#557eaa", "#8001c3", "#0f3cf0", "#341256"], None)),
    "nec": ("test_nec_ir", "both_directions", {}, 1000, (
        "ir_nec:ir=p4:polarity=active-high:cd_freq=38000", "(Address|Command|code)", True,
        ["Leader code", "Address: 0x5A", "Address#: 0xA5", "Command: 0x16", "Command#: 0xE9", "Repeat code"], "error")),
    # The sigrok that Ubuntu carries takes the quiet line before a frame for a break, so main() starts at the real one.
    # It also expects 512 slots before the next break, so only the first frame is checked.
    "dmx": ("test_dmx", "sends_frames", AT60, 100, (
        "dmx512:dmx=p0", r"/ 0x|: Break|: MAB|: Start code|: Channel", True,
        ["Break", "MAB", "Start code", "0 / 0x0", "Channel 1", "255 / 0xff", "Channel 2", "0 / 0x0", "Channel 3", "85 / 0x55",
         "Channel 4", "170 / 0xaa", "Channel 5", "1 / 0x1", "Channel 6", "128 / 0x80", "Channel 7", "126 / 0x7e"], None)),
    "lin": ("test_lin", "one_of_each", {"LIN_RATE": "20000"}, 1000, (
        "uart:rx=p0:baudrate=20000,lin", "^lin", False,
        ["Sync", "ID: 21 Parity: 1 (ok)", "Data: 0x55", "Data: 0x01", "Checksum: 0x48"], None)),
    "midi": ("test_uart_family", "midi", AT60, 1000, (
        "uart:rx=p0:baudrate=31250,midi", "^midi", False, ["velocity = 100)", "velocity = 0)"], "(?i)unknown|error")),
    # sigrok works out the checksum itself.
    "modbus": ("test_uart_family", "modbus", AT60, 200, (
        "uart:rx=p0:baudrate=115200,modbus:cschannel=RX:scchannel=TX", "^modbus", False,
        ["CRC correct", "Function 6: Write Single Register", "CRC correct"], "(?i)error|should be")),
    "can": ("test_can", "frames.rate=500", AT60, 20, (
        "can:can_rx=p0:nominal_bitrate=500000", "Start of|Identifier: |Data |ACK slot|End of|[Ee]rror", True,
        ["Start of frame", "Identifier: 677 (0x2a5)", "Data length code: 8", *(
            f"Data byte {n}: 0x{byte}" for n, byte in enumerate("00 ff 55 01 80 f8 07 3c".split())),
         "ACK slot: ACK", "End of frame"], None)),
    "usb-low": ("test_usb", "side=exact", {}, 20, usb("low")),
    "usb-full": ("test_usb", "side=exact", FULL, 4, usb("full")),
}


def found(lines, expected, consecutive):
    """Does each expected text end a line, in this order?"""
    if consecutive:
        return any(all(line.endswith(": " + text) for line, text in zip(lines[at:], expected))
                   for at in range(len(lines) - len(expected) + 1))
    rest = iter(lines)
    return all(any(line.endswith(text) for line in rest) for text in expected)


def record(name, module, test, settings):
    out = ROOT / "out" / f"decode-{name}"
    subprocess.run([sys.executable, "tests/chip/run.py", str(out), module, test], cwd=ROOT, check=True,
                   env={**os.environ, **settings, "PIN_LOG": "1"}, stdout=subprocess.DEVNULL)
    return out / "pins.vcd"


def frames(wires, wire):
    """10BASE-T frames on one wire of a pair, preamble removed and checksum kept: Manchester, a rise in mid-bit is a 1.

    This step is ours, as sigrok has no decoder for it. What the bytes mean is left to Wireshark.
    """
    time, bursts, result = 0, [], []
    for line in wires.read_text().split("$enddefinitions $end\n")[1].split():
        if line[0] == "#":
            time = int(line[1:])
        elif line[1] == wire:
            if not bursts or time - bursts[-1][-1][0] > 250:
                bursts.append([])
            bursts[-1].append((time, int(line[0])))
    for burst in bursts:
        while burst and not burst[0][1]:
            burst.pop(0)
        if len(burst) < 100:
            continue                            # a link pulse, or noise
        end = max(time for time, level in burst if level)       # the 300 ns end marker follows
        middle, bits, level = burst[0][0], [], 0                # the middle of the first bit, a 1
        while middle <= end + 25:
            while burst and burst[0][0] <= middle + 25:
                time, level = burst.pop(0)
                if time >= middle - 25:
                    middle = time               # follow the sender's clock
            bits.append(level)
            middle += 100
        start = next(n for n in range(len(bits)) if bits[n:n + 2] == [1, 1]) + 2      # after 10101011
        data = bits[start:]
        assert len(data) % 8 == 0, f"{len(data)} bits after the preamble"
        result.append(bytes(sum(bit << i for i, bit in enumerate(data[n:n + 8])) for n in range(0, len(data), 8)))
    return result


def wireshark(found, expected, folder):
    """Wireshark must read these frames as expected, find every checksum good, and refuse a damaged copy."""
    damaged = bytearray(found[0])
    damaged[20] ^= 1
    capture = folder / "frames.pcap"
    # Link type 1 is Ethernet. The upper bits say that four bytes of checksum are included.
    capture.write_bytes(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 0x24000001) + b"".join(
        struct.pack("<IIII", n, 0, len(frame), len(frame)) + frame for n, frame in enumerate([*found, bytes(damaged)])))
    fields = ["eth.dst", "eth.src", "eth.type", "data.data", "eth.fcs.status"]
    done = subprocess.run(["tshark", "-r", "-", "-o", "eth.check_fcs:TRUE", "-T", "fields",
                           *(part for field in fields for part in ("-e", field))],
                          input=capture.read_bytes(), capture_output=True)      # Ubuntu may forbid it to open the file
    got = [line.split("\t") for line in done.stdout.decode().splitlines()]
    want = [[body[:6].hex(":"), body[6:12].hex(":"), "0x" + body[12:14].hex(), body[14:].hex(), "1"] for body in expected]
    good = len(want) > 0 and got[:-1] == want and got[-1][-1] == "0"
    if not good:
        print(done.stderr.decode()[-500:], *got, "expected", *want, sep="\n")
    return good


def pings(capture):
    """Wireshark must match both pings of tests/chip/demo_network.py with their replies, and refuse a damaged copy."""
    whole, name = capture.read_bytes(), "ip.checksum.status icmp.type icmp.checksum.status icmp.resp_to".split()
    results = []
    for content in (whole, whole[:-1] + bytes([whole[-1] ^ 1])):
        done = subprocess.run(["tshark", "-r", "-", "-o", "ip.check_checksum:TRUE", "-T", "fields",
                               "-e", "arp.opcode", *(part for field in name for part in ("-e", field))],
                              input=content, capture_output=True)
        results.append([line.split("\t") for line in done.stdout.decode().splitlines()])
    want = [["1", "", "", "", ""], ["2", "", "", "", ""], ["", "1", "8", "1", ""], ["", "1", "0", "1", "3"],
            ["1", "", "", "", ""], ["2", "", "", "", ""], ["", "1", "8", "1", ""], ["", "1", "0", "1", "7"]]
    good = results[0] == want and results[1][:-1] == want[:-1] and results[1][-1][3] == "0"
    if not good:
        print(done.stderr.decode()[-500:], *results, "expected", want, sep="\n")
    print(f"{'PASS' if good else 'FAIL'} ping, to the chip and through it: Wireshark "
          + ("matched both replies and refused a damaged copy" if good else "disagrees"))
    return good


def ethernet():
    """The sending program, then the two-way program: its replies, and the frames it accepted. Then the ping demo."""
    at60 = {"ETH_CLOCK_HZ": "60000000"}
    with ThreadPoolExecutor() as pool:
        sender = pool.submit(record, "ethernet", "test_ethernet", "sends_frames", at60)
        duplex = pool.submit(record, "ethernet-duplex", "test_ethernet_duplex", "answers_and_keeps_the_link", at60)
        demo = pool.submit(record, "ethernet-demo", "demo_network", "-", at60)
    wires, expected = sender.result(), []
    for number, source in enumerate([1, 1, 1, 0x77]):       # as in test_ethernet
        message = bytes([15 - number]) + bytes((17 * number + 29 * i) & 255 for i in range(15 - number))
        expected.append(b"\xff" * 6 + bytes([2, 0, 0, 0, 0, source]) + b"\x88\xb5" + message.ljust(46, b"\0"))
    parts = {"the sending program": (frames(wires, "I"), expected, wires.parent)}
    wires = duplex.result()
    both = json.loads(wires.with_name("frames.json").read_text())
    for title, wire, key in (("the two-way program's replies", "I", "sent"), ("frames the two-way program accepted", "C", "taken")):
        parts[title] = frames(wires, wire), [bytes.fromhex(body) for body in both[key]], wires.parent
    good = True
    for title, part in parts.items():
        fine = wireshark(*part)
        good &= fine
        print(f"{'PASS' if fine else 'FAIL'} ethernet, {title}: Wireshark "
              + (f"read all {len(part[1])} frames and refused a damaged copy" if fine else "disagrees"))
    demo.result()
    good &= pings(ROOT / "docs/network-demo.pcap")          # just written by the demo
    return 0 if good else 1


def main(name):
    if name == "ethernet":
        return ethernet()
    module, test, settings, step, (decoders, keep, consecutive, expected, never) = CASES[name]
    wires = record(name, module, test, settings)
    # The recording stops at the last change of a wire, which can be before the last bit ends.
    with wires.open("a") as file:
        file.write(f"#{int(wires.read_text().rsplit('#', 1)[1].split()[0]) + 200_000}\n")
    if name == "dmx":
        head, body = wires.read_text().split("$enddefinitions $end\n")
        wires.write_text(head + "$enddefinitions $end\n" + body[body.rindex("#", 0, body.index("\n0A\n")):])
    done = subprocess.run(["sigrok-cli", "-I", f"vcd:downsample={step}", "-i", str(wires), "-P", decoders],
                          capture_output=True, text=True)
    lines = [line for line in done.stdout.splitlines() if re.search(keep, line)]
    bad = [line for line in done.stdout.splitlines() if never and re.search(never, line)]
    # The USB test's host damages one packet on purpose. sigrok must notice that one, and no other.
    if name.startswith("usb"):
        bad = [] if len(bad) == 1 and "CRC16" in bad[0] else bad or ["the damaged packet was not noticed"]
    # One changed value must be missed, or the comparison proves nothing.
    control = found(lines, expected[:-1] + [expected[-1] + "?"], consecutive)
    good = found(lines, expected, consecutive) and not bad and not control
    print(f"{'PASS' if good else 'FAIL'} {name}: sigrok {'read' if good else 'did not read'} {' | '.join(expected)}")
    if not good:
        print(done.stderr[-500:], *bad[:5], *lines[:120], sep="\n")
    return 0 if good else 1


if __name__ == "__main__":
    if sys.argv[1] == "--list":
        print(json.dumps([*CASES, "ethernet"]))
    else:
        sys.exit(main(sys.argv[1]))
