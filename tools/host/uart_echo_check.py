"""Paced binary echo check for pe_uart_echo_top; requires pySerial for hardware.

One outstanding byte per port avoids the fixed demo's finite-buffer rate limit.
This checks an attached echo path, not its implementation or timing closure.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import sys
import time


class EchoFailure(Exception):
    pass


def payload(channel, rounds):
    # Odd multiplier visits all 256 values; distinct channel/round offsets expose
    # swapped cables and stale repeated responses. Includes binary control bytes.
    return bytes((i * 73 + channel * 90 + r * 37) & 255
                 for r in range(rounds) for i in range(256))


def check_echo(port, data, baud, timeout, settle, quiet, sleep=time.sleep):
    """Use a serial-like object; fail without discarding unexpected input.

    Every read/write is bounded by the transport timeout. No flush() call: some
    drivers can block indefinitely there, and receiving the echo drains the byte.
    """
    if not data:
        raise ValueError("empty payload cannot establish an echo pass")
    port.timeout = timeout
    port.write_timeout = timeout
    sleep(max(settle, 20.0 / baud))  # exceeds RX's ten-bit idle qualification
    port.timeout = quiet
    stale = port.read(1)
    if stale:
        raise EchoFailure(f"unexpected input before first write: {stale.hex()}")
    port.timeout = timeout
    for index, expected in enumerate(data):
        sent = port.write(bytes([expected]))
        if sent != 1:
            raise EchoFailure(f"byte {index}: short write ({sent!r}/1)")
        received = port.read(1)
        if not received:
            raise EchoFailure(f"byte {index}: timeout waiting for {expected:02x}")
        if received != bytes([expected]):
            raise EchoFailure(
                f"byte {index}: expected {expected:02x}, received {received.hex()}")
    port.timeout = quiet
    extra = port.read(1)
    if extra:
        raise EchoFailure(f"unexpected trailing byte: {extra.hex()}")
    return len(data)


def open_serial(name, baud, timeout):
    import serial
    port = serial.Serial(port=None, baudrate=baud, bytesize=serial.EIGHTBITS,
                         parity=serial.PARITY_NONE, stopbits=serial.STOPBITS_ONE,
                         timeout=timeout, write_timeout=timeout,
                         xonxoff=False, rtscts=False, dsrdtr=False)
    # Only TX/RX/GND are required. Set control-line intentions before opening;
    # the OS/adapter may nevertheless pulse them, so do not wire them to reset.
    port.dtr = False
    port.rts = False
    port.port = name
    try:
        port.open()
    except Exception:
        port.close()
        raise
    return port


def run_channel(channel, name, baud, args, factory=open_serial):
    data = payload(channel, args.rounds)
    result = {"channel": channel, "port": name, "baud": baud,
              "bytes_expected": len(data), "payload_sha256": hashlib.sha256(data).hexdigest(),
              "status": "FAIL"}
    start = time.monotonic()
    port = None
    try:
        port = factory(name, baud, args.timeout)
        result["bytes_verified"] = check_echo(
            port, data, baud, args.timeout, args.settle, args.quiet)
        result["status"] = "PASS"
    except Exception as exc:
        result["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        if port is not None:
            try:
                port.close()
            except Exception as exc:
                result["status"] = "FAIL"
                result["close_error"] = f"{type(exc).__name__}: {exc}"
        result["elapsed_seconds"] = round(time.monotonic() - start, 6)
    return result


def positive_int(value):
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError("must be positive")
    return number


def positive_float(value):
    number = float(value)
    if not math.isfinite(number) or number <= 0:
        raise argparse.ArgumentTypeError("must be finite and positive")
    return number


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="list ports without opening them")
    parser.add_argument("--port0", help="explicit channel 0 serial port, e.g. COM5")
    parser.add_argument("--port1", help="optional channel 1 serial port, e.g. COM6")
    parser.add_argument("--baud0", type=positive_int, default=115200)
    parser.add_argument("--baud1", type=positive_int, default=57600)
    parser.add_argument("--rounds", type=positive_int, default=4, help="256 bytes per round per port")
    parser.add_argument("--timeout", type=positive_float, default=1.0, help="seconds per read/write")
    parser.add_argument("--settle", type=positive_float, default=0.25, help="initial idle seconds")
    parser.add_argument("--quiet", type=positive_float, default=0.1, help="initial/final silence seconds")
    parser.add_argument("--report", type=Path, help="write JSON evidence to this path")
    args = parser.parse_args(argv)
    if not args.list and not (args.port0 or args.port1):
        parser.error("specify --port0 and/or --port1; ports are never auto-selected")
    if args.port0 and args.port1 and args.port0.casefold() == args.port1.casefold():
        parser.error("channels require distinct serial ports")
    try:
        import serial
        from serial.tools import list_ports
    except ImportError:
        print("pySerial is required: python -m pip install -r tools/host/requirements.txt",
              file=sys.stderr)
        return 2
    if args.list:
        for port in sorted(list_ports.comports(), key=lambda p: p.device):
            print(f"{port.device}: {port.description} [{port.hwid}]")
        return 0
    channels = [(0, args.port0, args.baud0), (1, args.port1, args.baud1)]
    channels = [entry for entry in channels if entry[1]]
    with ThreadPoolExecutor(max_workers=len(channels)) as executor:
        jobs = [executor.submit(run_channel, *entry, args) for entry in channels]
        results = [job.result() for job in jobs]
    passed = all(result["status"] == "PASS" for result in results)
    report = {"schema": 1, "test": "paced-uart-echo", "status": "PASS" if passed else "FAIL",
              "completed_utc": datetime.now(timezone.utc).isoformat(),
              "scope": "Selected serial echo paths only; not proof of FPGA origin or timing closure",
              "pyserial_version": serial.__version__,
              "script_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
              "settings": {"rounds": args.rounds, "timeout_seconds": args.timeout,
                           "settle_seconds": args.settle, "quiet_seconds": args.quiet},
              "channels": results}
    rendered = json.dumps(report, indent=2)
    print(rendered)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered + "\n", encoding="utf-8")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
