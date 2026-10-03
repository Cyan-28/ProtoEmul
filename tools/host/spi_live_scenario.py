"""Directed live peer scenario through the public client, with pad-only observations."""
from proto_asm import make_image
from spi_client import ActivationFailed


def live_peer_scenario(client, transport, uart):
    period = 2304

    def upload(program, channel, bank, tag, bit_period):
        source, _, _ = make_image(program, 32, channel, bank, tag, bit_period)
        return client.upload(source)

    def activate(channel, image):
        client.commit(channel, 64, enable=True)
        return client.wait_active(channel, image['bank'], image['tag'])

    def frames_since(index, channel):
        return [f for f in transport.uart_frames[index:] if f[0] == channel]

    def finish_frames(index, channel, count):
        for _ in range(50):
            if len(frames_since(index, channel)) >= count:
                return
            transport.advance(4000)
        raise AssertionError('UART stream did not complete')

    # Two queued bytes establish the unperturbed start-to-start spacing for this
    # program and period. A full stop interval is deliberately part of the program.
    transport.monitor_uart(1, period)
    peer_image = upload(uart, 1, 0, 0x631, period)
    activate(1, peer_image)
    baseline_index = len(transport.uart_frames)
    for value in (0x55, 0xaa):
        client.put_byte(1, value)
    finish_frames(baseline_index, 1, 2)
    transport.advance(4000)  # Finish the second stop/idle interval before staging.
    baseline = frames_since(baseline_index, 1)
    assert [f[1] for f in baseline] == [0x55, 0xaa]
    spacing_ns = baseline[1][3] - baseline[0][3]
    assert spacing_ns >= 10 * period * 10

    # Test fixture, not a device protocol: pin 1 is undriven/pulled high in this
    # harness, so WAITPIN 1,0 blocks indefinitely without ever declaring SAFE.
    stalled = 'PIN 1, 1, 1\nWAITPIN 1, 0\nTRAP\n'
    stalled_image = upload(stalled, 0, 1, 0x630, 113)
    # Channel 0 ceases to be UART during the fixture and explicit reset. Keep the
    # peer decoder armed continuously; rearm channel 0 after UART activation.
    transport.monitor_uart(0, 0)
    peer_before = client.status(1)
    stream_index = len(transport.uart_frames)
    peer_values = [0x55, 0xaa, 0x00, 0xff, 0x39]
    for value in peer_values:
        client.put_byte(1, value)
    # Choose a reproducible phase: the observed swap, timeout and recovery must
    # each overlap a data frame, rather than the program's normal stop/idle gap.
    transport.advance(period)
    window_start = transport.time_ns()

    # Replacement succeeds while the peer is transmitting. The new program then
    # stalls at an external-input wait, preventing another safe replacement.
    active = activate(0, stalled_image)
    assert active['active_valid'] and not active['error']
    swap_observed = transport.time_ns()
    successor = upload(uart, 0, 0, 0x632, 113)
    client.commit(0, 128, enable=True)
    try:
        client.wait_active(0, successor['bank'], successor['tag'])
    except ActivationFailed as exc:
        failed = exc.status
        assert failed['error'] and failed['timeout_seen'] and not failed['active_valid']
        assert failed['bank'] == bool(stalled_image['bank'])
        assert failed['resident_tag'] == stalled_image['tag']
    else:
        raise AssertionError('unsafe wait unexpectedly permitted replacement')
    timeout_observed = transport.time_ns()

    # Reset and reload only the failed channel. No global or peer reset, implicit
    # transport retry or internal signal override is used.
    client.control(0, released=False)
    reset = client.status(0)
    assert not reset['reset_released'] and not reset['active_valid']
    client.control(0)
    recovered = upload(uart, 0, 1, 0x633, 113)
    status = activate(0, recovered)
    assert status['enabled'] and not status['error'] and not status['timeout_seen']
    transport.monitor_uart(0, 113)
    client.put_byte(0, 0x5a)
    recovery_observed = transport.time_ns()
    peer_after = client.status(1)
    assert peer_after == peer_before, (peer_before, peer_after)
    finish_frames(stream_index, 1, len(peer_values))
    transport.advance(4000)

    frames = frames_since(stream_index, 1)
    assert [f[1] for f in frames] == peer_values, frames
    assert all(f[2] == period for f in frames)
    spacings = [b[3]-a[3] for a,b in zip(frames, frames[1:])]
    assert spacings == [spacing_ns] * 4, (spacing_ns, spacings)
    assert frames[0][3] < window_start < swap_observed < timeout_observed < recovery_observed
    # Require at least one complete peer frame spanning each observed milestone,
    # not merely traffic somewhere before and after a long interruption.
    for milestone in (window_start, swap_observed, timeout_observed, recovery_observed):
        assert any(f[3] <= milestone < f[3]+10*period*10 for f in frames), (milestone, frames)
    repaired_frames = frames_since(stream_index, 0)
    assert [(f[1],f[2]) for f in repaired_frames] == [(0x5a,113)], repaired_frames
    return {'peer_channel':1, 'peer_bit_period_clocks':period,
            'directed_phase_offset_clocks':period,
            'baseline_start_spacing_ns':spacing_ns, 'peer_start_spacings_ns':spacings,
            'peer_bytes':peer_values, 'peer_frame_start_ns':[f[3] for f in frames],
            'window_start_ns':window_start, 'swap_observed_ns':swap_observed,
            'timeout_observed_ns':timeout_observed, 'recovery_observed_ns':recovery_observed,
            'watchdog_system_clocks':128, 'peer_status_unchanged':True,
            'failed_channel_recovered_byte':0x5a}
