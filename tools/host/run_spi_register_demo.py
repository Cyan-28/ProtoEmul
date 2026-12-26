"""Two-register device and status-image swap through the real SPI host client."""
import argparse
import json
import os
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'tools/assembler'))
from proto_asm import make_image
from spi_client import SpiClient, CommandRejected
from spi_host import Result
from spi_peripheral_sim import PeripheralSim


class RegisterSim(PeripheralSim):
    def bit(self, mosi, expected):
        self.drive(int(mosi)); self.advance(32)
        pads,data,enables=self.pins()
        assert not enables & 0xb, 'device drives controller-owned pins'
        assert not (enables & data & 4), 'MISO driven high instead of open drain'
        assert bool(pads & 4)==bool(expected), 'register reply mismatch'
        self.drive(2 | int(mosi)); self.advance(32)
        high_pads,high_data,high_enables=self.pins()
        assert (high_pads & 4)==(pads & 4) and (high_enables & 4)==(enables & 4), 'MISO changed during high phase'
        assert not (high_enables & high_data & 4), 'MISO driven high instead of open drain'

    def read_register(self, address, reply):
        self.select()
        outgoing=(address<<8)|0xff
        for bit in range(15,-1,-1):
            self.bit((outgoing>>bit)&1,(reply>>bit)&1)
        self.deselect()


def run(runtime, simulation, out, wrong_register=False):
    env=os.environ.copy()
    env['PATH']=str(runtime.resolve().parent)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    source=(ROOT/'programs/spi_register_pair_proto.asm').read_text()
    uart=(ROOT/'programs/uart_tx_8n1_proto.asm').read_text()
    with RegisterSim(runtime,simulation,env=env,log=out/'wire.log') as wire:
        client=SpiClient(wire.exchange,depth=wire.depth)
        def upload(program,ch,bank,tag,period=8):
            image,_,used=make_image(program,32,ch,bank,tag,period)
            assert used==(31 if ch==0 else 12)
            return client.upload(image)
        def activate(ch,image):
            client.commit(ch,64,enable=True)
            return client.wait_active(ch,image['bank'],image['tag'])
        wire.drive(8)
        client.control(0);client.control(1)
        first=upload(source.replace('JBIT 0, 1, status','JBIT 0, 0, status') if wrong_register else source,0,1,0xb01)
        activate(0,first)
        wire.read_register(0,0xa5);wire.read_register(1,0x5a)
        peer=upload(uart,1,1,0xb02,4096)
        wire.monitor_uart(1,4096);activate(1,peer)
        before=client.status(1)
        for value in (0x55,0xaa,0x39):client.put_byte(1,value)
        successor=upload(source.replace('MOVI 0x5a','MOVI 0xe1'),0,0,0xb03)
        wire.select();wire.bit(0,0)
        client.commit(0,60000,enable=True)
        pending=client.status(0)
        assert pending['update_pending'] and pending['bank'] and pending['active_valid']
        for bit in range(14,-1,-1):wire.bit((0x0100>>bit)&1,(0x005a>>bit)&1)
        wire.deselect();activate_status=client.wait_active(0,successor['bank'],successor['tag'])
        assert not activate_status['error']
        swap_time=wire.time_ns()
        # The status register changes while the identity stays stable, including aliases.
        for address,reply in ((0,0xa5),(1,0xe1),(0xfe,0xa5),(0xff,0xe1)):
            wire.read_register(address,reply)
        try:client.get_byte(0)
        except CommandRejected as exc:assert exc.response.result==Result.WOULD_BLOCK
        else:raise AssertionError('register device unexpectedly populated host RX')
        assert client.status(1)==before
        for _ in range(30):
            if len(wire.uart_frames)==3:break
            wire.advance(5000)
        frames=wire.uart_frames
        assert [f[1] for f in frames]==[0x55,0xaa,0x39]
        assert any(f[3]<=swap_time<f[3]+4096*100 for f in frames), (swap_time,frames)
        intervals=[b[3]-a[3] for a,b in zip(frames,frames[1:])]
        assert intervals[0]==intervals[1],intervals
        summary=dict(status='PASS',uploads=3,completed_register_reads=7,peer_frames=3,
            peer_intervals_ns=intervals,swap_observed_ns=swap_time,
            initial_registers=[0xa5,0x5a],replacement_registers=[0xa5,0xe1],
            host_rx_unused=True,hardware_adapter_tested=False)
        (out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8')
        print('PASS SPI registers via Python host: 3 uploads, 7 reads, ID unchanged, status swapped, 3 peer frames')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--runtime',type=Path,required=True)
    p.add_argument('--simulation',type=Path,required=True)
    p.add_argument('--out',type=Path,required=True)
    p.add_argument('--wrong-register',action='store_true')
    a=p.parse_args();run(a.runtime,a.simulation,a.out,a.wrong_register)
