"""Record a test's wires and let sigrok, a logic analyser program we did not write, decode them.

python tests/decode.py NAME      needs sigrok-cli, so it runs on Linux (GitHub Actions)
python tests/decode.py --list    the names, as JSON
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
AT60 = {"USB_CLOCK_HZ": "60000000"}
FULL = {**AT60, "USB_SPEED": "full", "ETH_CLOCK_HZ": "60000000"}
# Name: test module, test, environment, nanoseconds per sample, sigrok decoders
CASES = {
    "uart": ("demo_live_swap", "-", AT60, 100, "uart:rx=p0:baudrate=11521"),
    **{f"spi{mode}": ("test_spi_modes", "modes_1_2_3", {}, 10,
                      f"spi:clk=p5:mosi=p4:miso=p6:cs=p7:cpol={mode >> 1}:cpha={mode & 1}") for mode in (1, 2, 3)},
    "i2c": ("test_i2c_speed", "name=fast.edges=slow", AT60, 10, "i2c:scl=p5:sda=p4"),
    "i2c-target": ("test_i2c_target", "transfers.name=fast.late=False", {}, 10, "i2c:scl=p5:sda=p4"),
    "jtag": ("test_jtag", "reads_idcode", AT60, 10, "jtag:tdi=p4:tck=p5:tdo=p6:tms=p7"),
    "swd": ("test_swd", "debug_port", {**AT60, "SWD_DELAY": "10"}, 4, "swd:swdio=p4:swclk=p5"),
    "ps2": ("test_ps2", "keyboard", AT60, 100, "ps2:data=p4:clk=p5"),
    "mdio": ("test_mdio", "phy_registers", AT60, 10, "mdio:mdio=p4:mdc=p5"),
    "onewire": ("test_onewire", "thermometer", AT60, 100, "onewire_link:owr=p4,onewire_network"),
    "ws2812": ("test_ws2812", "full_colour", AT60, 10, "rgb_led_ws281x:din=p4"),
    "nec": ("test_nec_ir", "both_directions", {}, 1000, "ir_nec:ir=p4:polarity=active-high:cd_freq=38000"),
    "dmx": ("test_dmx", "sends_frames", AT60, 100, "dmx512:dmx=p0:invert=yes"),
    "lin": ("test_lin", "one_of_each", {"LIN_RATE": "20000"}, 1000, "uart:rx=p0:baudrate=20000,lin"),
    "can": ("test_can", "frames.rate=500", AT60, 20, "can:can_rx=p0:nominal_bitrate=500000"),
    "usb-low": ("test_usb", "side=exact", {}, 20, "usb_signalling:dp=p0:dm=p1:signalling=low-speed,usb_packet"),
    "usb-full": ("test_usb", "side=exact", FULL, 4, "usb_signalling:dp=p0:dm=p1:signalling=full-speed,usb_packet"),
}


def main(name):
    module, test, settings, step, decoders = CASES[name]
    out = ROOT / "out" / f"decode-{name}"
    subprocess.run([sys.executable, "tests/chip/run.py", str(out), module, test], cwd=ROOT, check=True,
                   env={**os.environ, **settings, "PIN_LOG": "1"}, stdout=subprocess.DEVNULL)
    command = ["sigrok-cli", "-I", f"vcd:downsample={step}", "-i", str(out / "pins.vcd"), "-P", decoders]
    print(" ".join(command))
    done = subprocess.run(command, capture_output=True, text=True)
    print(done.stderr[-1500:])
    lines = done.stdout.splitlines()
    print(len(lines), "lines")
    drop = r": ([01JK]|SE0|Bit: .|(Start|Stop) bit|[A-Z1-2-]+-[ID]R|RUN-TEST/IDLE|SOP|EOP|Bit stuff.*|SYNC:.*|Sync:.*)$"
    lines = [line for line in lines if not re.search(drop, line) and not line.startswith("usb_signalling")]
    print("\n".join(lines))


if __name__ == "__main__":
    print(json.dumps(list(CASES))) if sys.argv[1] == "--list" else main(sys.argv[1])
