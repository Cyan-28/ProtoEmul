"""Source-pinned SPI register pair feasibility checks using native open-source Icarus."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT/'tools/assembler'))
from generate_spi_register_pair import generate
from proto_asm import assemble
sys.path.insert(0,str(ROOT/'tools/host'))
from run_spi_client_rtl import manifest_sources


def run(out, quick=False):
    if out.exists():
        raise ValueError('Use a fresh output directory to preserve evidence')
    out.mkdir(parents=True)
    simbin = ROOT/'.local-tools/iverilog/ucrt64/bin'
    env = os.environ.copy()
    env['PATH'] = str(simbin)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    names = ['run-spi-register-pair.py','tools/assembler/generate_spi_register_pair.py',
             'tools/assembler/proto_asm.py','tools/host/dev_image.py','programmable-proto.f',
             'programs/spi_register_pair_proto.asm','programs/uart_tx_8n1_proto.asm',
             'src/bench/tb_spi_register_pair.sv']
    names += (ROOT/'programmable-proto.f').read_text().splitlines()
    names += list(manifest_sources('spi-host-proto.f')) + [
        'src/bench/tb_spi_client_bridge.sv','tools/host/run_spi_register_demo.py',
        'tools/host/run_spi_client_rtl.py','tools/host/spi_peripheral_sim.py',
        'tools/host/spi_sim.py','tools/host/spi_client.py','tools/host/spi_host.py']
    sha = lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes = {name:sha(ROOT/name) for name in names}
    source = (ROOT/'programs/spi_register_pair_proto.asm').read_text()
    assert assemble(source,32)[1]==31
    try:
        assemble(source,16)
    except ValueError as error:
        assert 'does not fit' in str(error)
    else:
        raise AssertionError('31-word peripheral must not be accepted in a 16-word bank')
    generate(out/'images')
    for mutation in ('wrong_register','ignore_abort','drive_high'):
        generate(out/mutation,mutation)
    results = []
    record = dict(status='RUNNING',source_sha256=hashes,variants=results,quick=quick,
                  compiler_sha256=sha(simbin/'iverilog.exe'),runtime_sha256=sha(simbin/'vvp.exe'),
                  scope='Native RTL phase/abort matrix plus Python client through actual host SPI; no physical board')

    def save():
        (out/'result.json').write_text(json.dumps(record,indent=2)+'\n',encoding='utf-8')

    def tool(command,log):
        log.with_suffix('.command.json').write_text(json.dumps(command,indent=2)+'\n',encoding='utf-8')
        with log.open('w',encoding='utf-8') as stream:
            result = subprocess.run(command,cwd=ROOT,env=env,stdout=stream,stderr=subprocess.STDOUT,timeout=900)
        return result.returncode,log.read_text()

    def variant(config):
        latch,h,phase,cases = config
        stem = f'l{latch}_h{h}_p{phase}_n{cases}'
        binary = out/(stem+'.vvp')
        command = [str(simbin/'iverilog.exe'),'-g2012','-Wall','-s','tb_spi_register_pair',
            f'-Ptb_spi_register_pair.USE_LATCHES={latch}',f'-Ptb_spi_register_pair.H={h}',
            f'-Ptb_spi_register_pair.PHASE={phase}',f'-Ptb_spi_register_pair.BYTE_CASES={cases}',
            '-o',str(binary),'-c','programmable-proto.f','src/bench/tb_spi_register_pair.sv']
        code,text = tool(command,out/(stem+'-compile.log'))
        if code: raise RuntimeError('Compile failed: '+stem)
        code,text = tool([str(simbin/'vvp.exe'),str(binary),'+vectors='+str(out/'images/images.mem')],out/(stem+'.log'))
        verdict = next((line for line in text.splitlines() if line.startswith('PASS spi_register_pair ')),None)
        if code or not verdict: raise RuntimeError('Simulation failed: '+stem+'\n'+text[-1200:])
        print(verdict,flush=True)
        return dict(variant=stem,exit_code=code,verdict=verdict,simulation_sha256=sha(binary))

    save()
    matrix = [(1,32,1,256 if not quick else 8)]
    matrix += [(1,24,p,8) for p in ((1,4,8) if quick else range(10))]
    matrix += [(0,24,4,8)]
    try:
        # Two small independent simulations; the Docker router keeps its own limits.
        with ThreadPoolExecutor(max_workers=2) as pool:
            for result in pool.map(variant,matrix):
                results.append(result);save()
        binary = out/'l0_h24_p4_n8.vvp'
        mutants = {}
        for mutation,expected in [('wrong_register','MISO matches selected register'),
                                  ('ignore_abort','MISO releases within 16 clocks'),
                                  ('drive_high','MISO is open drain, never driven high')]:
            code,text = tool([str(simbin/'vvp.exe'),str(binary),'+vectors='+str(out/mutation/'images.mem')],out/(mutation+'.log'))
            if code==0 or 'FATAL:' not in text or expected not in text:
                raise RuntimeError('Mutant did not fail at intended assertion: '+mutation+'\n'+text[-1200:])
            mutants[mutation] = dict(exit_code=code,expected_assertion=expected)
        record['mutations'] = mutants
        host = out/'host';host.mkdir()
        binary=host/'bridge.vvp'
        code,log=tool([str(simbin/'iverilog.exe'),'-g2012','-Wall','-s','tb_spi_client_bridge',
            '-o',str(binary),'-c','spi-host-proto.f','src/bench/tb_spi_client_bridge.sv'],host/'compile.log')
        if code:raise RuntimeError('Host compile failed: '+log[-1200:])
        command=[sys.executable,str(ROOT/'tools/host/run_spi_register_demo.py'),
            '--runtime',str(simbin/'vvp.exe'),'--simulation',str(binary)]
        code,log=tool(command+['--out',str(host)],host/'demo.log')
        if code or 'PASS SPI registers via Python host:' not in log:
            raise RuntimeError('Host demo failed: '+log[-2000:])
        print(log.strip(),flush=True)
        bad=host/'wrong-register';bad.mkdir()
        code,log=tool(command+['--out',str(bad),'--wrong-register'],bad/'demo.log')
        if code!=1 or 'AssertionError: register reply mismatch' not in log:
            raise RuntimeError('Host wrong-register control failed: '+log[-1200:])
        record['host']=dict(status='PASS',negative_control_exit=code,simulation_sha256=sha(binary),
            summary_sha256=sha(host/'summary.json'))
        assert all(sha(ROOT/name)==digest for name,digest in hashes.items())
        record.update(status='PASS',sources_unchanged=True)
        save()
        print(f'PASS SPI register pair: {len(matrix)} variants, 3 mutants, 31/32 words, inputs unchanged',flush=True)
    except BaseException as error:
        record.update(status='FAILED',error=str(error));save();raise


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--quick',action='store_true')
    args=parser.parse_args()
    run(args.out.resolve(),args.quick)
