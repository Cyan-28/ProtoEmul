"""Source-pinned Python-host/device-SPI integration and wrong-reply control."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from run_spi_client_rtl import ROOT, digest, manifest_sources


def run(out):
    out = out.resolve()
    if out.exists():
        raise ValueError('Use a fresh output directory')
    out.mkdir(parents=True)
    bin_dir = ROOT/'.local-tools/iverilog/ucrt64/bin'
    compiler, runtime = bin_dir/'iverilog.exe', bin_dir/'vvp.exe'
    sources = manifest_sources('spi-host-proto.f') | {
        'src/bench/tb_spi_client_bridge.sv', 'tools/host/run_spi_client_rtl.py',
        'tools/host/run_spi_device_rtl.py', 'tools/host/run_spi_device_demo.py',
        'tools/host/spi_peripheral_sim.py', 'tools/host/spi_sim.py',
        'tools/host/spi_client.py', 'tools/host/spi_host.py', 'tools/host/dev_image.py',
        'tools/assembler/proto_asm.py', 'programs/uart_tx_8n1_proto.asm',
        'programs/spi_peripheral_id_proto.asm'}
    hashes = {name:digest(ROOT/name) for name in sorted(sources)}
    record = dict(status='RUNNING', source_hashes=hashes, commands=[],
        compiler_sha256=digest(compiler), runtime_sha256=digest(runtime))
    env = os.environ.copy()
    env['PATH'] = str(bin_dir)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'

    def save():
        (out/'result.json').write_text(json.dumps(record,indent=2)+'\n',encoding='utf-8')

    def execute(command, log, tool_env=None):
        record['commands'].append(command); save()
        with log.open('w',encoding='utf-8') as stream:
            result = subprocess.run(command,cwd=ROOT,env=tool_env,stdout=stream,
                stderr=subprocess.STDOUT,timeout=1200)
        return result.returncode, log.read_text(encoding='utf-8')

    save()
    try:
        binary = out/'bridge.vvp'
        code, log = execute([str(compiler),'-g2012','-Wall','-s','tb_spi_client_bridge',
            '-o',str(binary),'-c','spi-host-proto.f','src/bench/tb_spi_client_bridge.sv'],out/'compile.log',env)
        if code: raise RuntimeError(log[-2000:])
        record['simulation_sha256']=digest(binary)
        command = [sys.executable,str(ROOT/'tools/host/run_spi_device_demo.py'),
            '--runtime',str(runtime),'--simulation',str(binary)]
        code, log = execute(command+['--out',str(out)],out/'demo.log')
        if code or 'PASS SPI device via Python host:' not in log:
            raise RuntimeError(log[-3000:])
        print(log.strip(),flush=True)
        mutant = out/'wrong-reply'; mutant.mkdir()
        code, log = execute(command+['--out',str(mutant),'--wrong-reply'],mutant/'demo.log')
        if code != 1 or 'AssertionError: device reply mismatch' not in log:
            raise RuntimeError('Wrong-reply control failed: '+log[-2000:])
        assert hashes == {name:digest(ROOT/name) for name in sorted(sources)}, 'sources changed'
        record.update(status='PASS',sources_unchanged=True,negative_control_exit=code,
            summary_sha256=digest(out/'summary.json'))
        save()
        print(f'PASS provenance: {len(hashes)} unchanged inputs; wrong reply detected',flush=True)
    except BaseException as error:
        record.update(status='FAILED',error=str(error)); save(); raise


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    run(parser.parse_args().out)
