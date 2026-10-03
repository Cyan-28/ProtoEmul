"""Drive the real SpiClient through SPI pins and decode UART output in Icarus."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tools/assembler'))
from proto_asm import make_image
from spi_client import SpiClient, CommandRejected, OutcomeUnknown
from spi_host import Result
from spi_sim import SimSpi
from spi_live_scenario import live_peer_scenario


def run(runtime, simulation, out):
    out.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    # The Windows Icarus build must not load the OSS suite's incompatible DLLs.
    if os.name == 'nt':
        env['PATH'] = str(runtime.resolve().parent)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    uart = (ROOT/'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    expected = []
    with SimSpi(runtime, simulation, env=env, log=out/'wire.log') as transport:
        client = SpiClient(transport.exchange, depth=transport.depth)
        assert transport.depth == 32 and transport.latches == 1
        assert not client.status(0)['reset_released']
        for channel,period in ((0,80),(1,91)):
            transport.monitor_uart(channel, period)
            client.control(channel)
            source, _, used = make_image(uart,32,channel,1,0x610+channel,period)
            assert used == 12
            image = client.upload(source)
            client.commit(channel,32)
            client.wait_active(channel,image['bank'],image['tag'])
            client.control(channel,enabled=True)
        for channel,period in ((0,80),(1,91)):
            for value in (0,255,0x55,0xaa,1,0x80,0x7f,0x42):
                client.put_byte(channel,value)
                expected.append((channel,value,period))
        transport.advance(3000)
        assert transport.events == expected, (transport.events, expected)
        # Replace a live, idle UART channel through the same upload/client API.
        # Monitor settings change only after all prior frames have completed.
        transport.monitor_uart(0,113)
        source, _, _ = make_image(uart,32,0,0,0x620,113)
        image = client.upload(source)
        client.commit(0,64,enable=True)
        status = client.wait_active(0,image['bank'],image['tag'])
        assert status['enabled'] and not status['timeout_seen']
        for channel,value,period in ((0,0x39,113),(1,0xc7,91)):
            client.put_byte(channel,value)
            expected.append((channel,value,period))
        transport.advance(3000)
        assert transport.events == expected
        live_result = live_peer_scenario(client, transport, uart)
        # Real hardware rejection must preserve the codec/client distinction.
        try:
            client.get_byte(0)
        except CommandRejected as exc:
            assert exc.response.result == Result.WOULD_BLOCK
        else:
            raise AssertionError('empty RX was acknowledged')
        # Closing this simulation represents a dead transport, not a device reset.
        transport.close()
        try:
            client.status(0)
        except OutcomeUnknown:
            pass
        else:
            raise AssertionError('dead transport was accepted')
    sources=['tools/host/spi_sim.py','tools/host/run_spi_sim_demo.py','tools/host/spi_live_scenario.py','tools/host/spi_client.py',
             'tools/host/spi_host.py','tools/host/dev_image.py','tools/assembler/proto_asm.py',
             'programs/uart_tx_8n1_proto.asm','src/bench/tb_spi_client_bridge.sv']
    hashes={name:hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in sources}
    result={'scope':'real Python client to Icarus SPI pins and UART wire decoder',
            'depth':32,'latches':1,'uploaded_images':7,'decoded_uart_frames':len(transport.events),
            'live_baud_replacement':True,'continuous_peer_uart_tested':True,
            'live_peer_scenario':live_result,
            'hardware_adapter_tested':False,'source_hashes':hashes}
    (out/'summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    print(f'PASS SPI client -> RTL: 7 image uploads, {len(transport.events)} UART frames, live peer through swap/timeout/reset recovery, real rejection and dead transport')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime',type=Path,required=True)
    parser.add_argument('--simulation',type=Path,required=True)
    parser.add_argument('--out',type=Path,default=ROOT/'build/spi-client-rtl')
    args=parser.parse_args()
    run(args.runtime,args.simulation,args.out)
