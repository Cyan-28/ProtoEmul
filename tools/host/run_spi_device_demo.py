"""Upload, exercise and replace a SPI device using the real Python host client."""
import argparse
import json
import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tools/assembler'))
from proto_asm import make_image
from spi_client import SpiClient, ActivationFailed, CommandRejected
from spi_host import Result
from spi_peripheral_sim import PeripheralSim


def run(runtime, simulation, out, wrong_reply=False):
    env = os.environ.copy()
    if os.name == 'nt':
        env['PATH'] = str(runtime.resolve().parent)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    program = (ROOT/'programs/spi_peripheral_id_proto.asm').read_text()
    uart = (ROOT/'programs/uart_tx_8n1_proto.asm').read_text()
    uploads = 0
    peer_period = 16384
    with PeripheralSim(runtime, simulation, env=env, log=out/'wire.log') as wire:
        client = SpiClient(wire.exchange, depth=wire.depth)

        def upload(source, channel, bank, tag, period=8):
            nonlocal uploads
            image, _, used = make_image(source, 32, channel, bank, tag, period)
            assert used == (31 if channel == 0 else 12)
            uploads += 1
            return client.upload(image)

        def activate(channel, image):
            client.commit(channel, 64, enable=True)
            return client.wait_active(channel, image['bank'], image['tag'])

        def empty():
            try:
                client.get_byte(0)
            except CommandRejected as exc:
                assert exc.response.result == Result.WOULD_BLOCK
            else:
                raise AssertionError('unexpected received byte')

        def finish_peer(start, count):
            for _ in range(150):
                if len(wire.uart_frames)-start >= count:
                    return wire.uart_frames[start:]
                wire.advance(16000)
            raise AssertionError('peer UART did not finish')

        wire.drive(8)
        for channel in (0, 1):
            client.control(channel)
        first = upload(program.replace('0xa5','0xa4') if wrong_reply else program, 0, 1, 0x901)
        activate(0, first)
        wire.transfer(0x96, 0xa5)
        assert client.get_byte(0) == 0x96
        peer = upload(uart, 1, 1, 0x902, peer_period)
        wire.monitor_uart(1, peer_period)
        activate(1, peer)
        for value in (0x55, 0xaa):
            client.put_byte(1, value)
        baseline = finish_peer(0, 2)
        assert [f[1] for f in baseline] == [0x55, 0xaa]
        spacing = baseline[1][3]-baseline[0][3]
        wire.advance(peer_period)
        before = client.status(1)
        stream_start = len(wire.uart_frames)
        values = [0x55, 0xaa, 0x00, 0xff, 0x39]
        for value in values:
            client.put_byte(1, value)
        wire.advance(peer_period)

        second = upload(program.replace('0xa5','0x5a'), 0, 0, 0x903)
        wire.select(); wire.bit(1, 1)
        # Host commands take real simulation time while device CS stays selected.
        client.commit(0, 60000, enable=True)
        pending = client.status(0)
        assert pending['update_pending'] and pending['active_valid'] and pending['bank']
        assert pending['resident_tag'] == first['tag']
        for bit in range(6, -1, -1):
            wire.bit((0xb6 >> bit) & 1, (0xa5 >> bit) & 1)
        wire.deselect()
        client.wait_active(0, second['bank'], second['tag'])
        swap_time = wire.time_ns()
        assert client.get_byte(0) == 0xb6  # Default policy preserves the old RX byte.
        wire.transfer(0x69, 0x5a)
        assert client.get_byte(0) == 0x69
        wire.select(); wire.bit(1, 0); wire.deselect()
        empty()  # Partial selected byte was aborted.

        # The receive queue does not prevent CS release when full.
        for value in (0x10, 0x20, 0x30, 0x40, 0xee):
            wire.transfer(value, 0x5a)
        overflow = client.basic_status(0)
        assert overflow['rx_overflow']
        assert [client.get_byte(0) for _ in range(4)] == [0x10, 0x20, 0x30, 0x40]
        empty()

        successor = upload(program, 0, 1, 0x904)
        wire.select(); wire.bit(0, 0)
        client.commit(0, 128, enable=True)
        try:
            client.wait_active(0, successor['bank'], successor['tag'])
        except ActivationFailed as exc:
            failed = exc.status
            assert failed['error'] and failed['timeout_seen'] and not failed['active_valid']
            assert not failed['bank'] and failed['resident_tag'] == second['tag']
        else:
            raise AssertionError('stalled external clock unexpectedly permitted swap')
        timeout_time = wire.time_ns()
        held = wire.pins()[1:]
        wire.drive(8); wire.advance(32)
        assert wire.pins()[1:] == held and held[1] & 4, 'ERROR must preserve held MISO enable'
        client.control(0, released=False)
        assert not wire.pins()[2] & 4, 'local reset must release MISO'
        client.control(0)
        recovered = upload(program, 0, 1, 0x905)
        activate(0, recovered)
        wire.transfer(0x3c, 0xa5)
        assert client.get_byte(0) == 0x3c
        recovery_time = wire.time_ns()
        assert client.status(1) == before
        frames = finish_peer(stream_start, len(values))
        assert [f[1] for f in frames] == values
        intervals = [b[3]-a[3] for a,b in zip(frames, frames[1:])]
        assert intervals == [spacing]*4, (spacing, intervals)
        for milestone in (swap_time, timeout_time, recovery_time):
            assert any(f[3] <= milestone < f[3]+10*peer_period*10 for f in frames), (milestone, frames)
        result = dict(status='PASS', images_uploaded=uploads, uart_frames=len(wire.uart_frames),
            peer_start_spacing_ns=spacing, peer_intervals_ns=intervals,
            swap_observed_ns=swap_time, timeout_observed_ns=timeout_time, recovery_observed_ns=recovery_time,
            rx_preserved_across_swap=True, overflow_detected=True, error_holds_miso=True,
            local_reset_releases_miso=True, hardware_adapter_tested=False)
        (out/'summary.json').write_text(json.dumps(result, indent=2)+'\n', encoding='utf-8')
        print(f'PASS SPI device via Python host: {uploads} uploads, completed swap, abort, overflow, timeout/recovery, {len(wire.uart_frames)} peer frames')


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime', type=Path, required=True)
    parser.add_argument('--simulation', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--wrong-reply', action='store_true')
    args=parser.parse_args()
    run(args.runtime, args.simulation, args.out, args.wrong_reply)
