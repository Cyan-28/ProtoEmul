"""Source-pinned SPI peripheral feasibility checks using native open-source Icarus."""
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
from generate_spi_peripheral import generate
from proto_asm import assemble


def run(out, quick=False):
    if out.exists():
        raise ValueError('Use a fresh output directory to preserve evidence')
    out.mkdir(parents=True)
    simbin = ROOT/'.local-tools/iverilog/ucrt64/bin'
    env = os.environ.copy()
    env['PATH'] = str(simbin)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    names = ['run-spi-peripheral.py','tools/assembler/generate_spi_peripheral.py',
             'tools/assembler/proto_asm.py','tools/host/dev_image.py','programmable-proto.f',
             'programs/spi_peripheral_id_proto.asm','programs/uart_tx_8n1_proto.asm',
             'src/bench/tb_spi_peripheral.sv']
    names += (ROOT/'programmable-proto.f').read_text().splitlines()
    sha = lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes = {name:sha(ROOT/name) for name in names}
    source = (ROOT/'programs/spi_peripheral_id_proto.asm').read_text()
    assert assemble(source,32)[1]==31
    try:
        assemble(source,16)
    except ValueError as error:
        assert 'does not fit' in str(error)
    else:
        raise AssertionError('31-word peripheral must not be accepted in a 16-word bank')
    generate(out/'images')
    for mutation in ('wrong_reply','ignore_abort','drive_deselected'):
        generate(out/mutation,mutation)
    results = []
    record = dict(status='RUNNING',source_sha256=hashes,variants=results,quick=quick,
                  scope='Programmable two-channel RTL; development loader; no physical board or SPI host transport')

    def save():
        (out/'result.json').write_text(json.dumps(record,indent=2)+'\n',encoding='utf-8')

    def tool(command,log):
        with log.open('w',encoding='utf-8') as stream:
            result = subprocess.run(command,cwd=ROOT,env=env,stdout=stream,stderr=subprocess.STDOUT,timeout=900)
        return result.returncode,log.read_text()

    def variant(config):
        latch,h,phase,cases = config
        stem = f'l{latch}_h{h}_p{phase}_n{cases}'
        binary = out/(stem+'.vvp')
        command = [str(simbin/'iverilog.exe'),'-g2012','-Wall','-s','tb_spi_peripheral',
            f'-Ptb_spi_peripheral.USE_LATCHES={latch}',f'-Ptb_spi_peripheral.H={h}',
            f'-Ptb_spi_peripheral.PHASE={phase}',f'-Ptb_spi_peripheral.BYTE_CASES={cases}',
            '-o',str(binary),'-c','programmable-proto.f','src/bench/tb_spi_peripheral.sv']
        code,text = tool(command,out/(stem+'-compile.log'))
        if code: raise RuntimeError('Compile failed: '+stem)
        code,text = tool([str(simbin/'vvp.exe'),str(binary),'+vectors='+str(out/'images/images.mem')],out/(stem+'.log'))
        verdict = next((line for line in text.splitlines() if line.startswith('PASS spi_peripheral ')),None)
        if code or not verdict: raise RuntimeError('Simulation failed: '+stem+'\n'+text[-1200:])
        print(verdict,flush=True)
        return dict(variant=stem,exit_code=code,verdict=verdict,simulation_sha256=sha(binary))

    save()
    matrix = [(1,32,1,256 if not quick else 8)]
    matrix += [(1,16,p,8) for p in ((1,4,8) if quick else range(10))]
    matrix += [(0,16,4,8)]
    try:
        # Two small independent simulations; the Docker router keeps its own limits.
        with ThreadPoolExecutor(max_workers=2) as pool:
            for result in pool.map(variant,matrix):
                results.append(result);save()
        binary = out/'l0_h16_p4_n8.vvp'
        mutants = {}
        for mutation,expected in [('wrong_reply','MISO bit matches programmed reply'),
                                  ('ignore_abort','MISO releases within 16 clocks'),
                                  ('drive_deselected','MISO releases within 16 clocks')]:
            code,text = tool([str(simbin/'vvp.exe'),str(binary),'+vectors='+str(out/mutation/'images.mem')],out/(mutation+'.log'))
            if code==0 or 'FATAL:' not in text or expected not in text:
                raise RuntimeError('Mutant did not fail at intended assertion: '+mutation+'\n'+text[-1200:])
            mutants[mutation] = dict(exit_code=code,expected_assertion=expected)
        record['mutations'] = mutants
        assert all(sha(ROOT/name)==digest for name,digest in hashes.items())
        record.update(status='PASS',sources_unchanged=True)
        save()
        print(f'PASS SPI peripheral: {len(matrix)} variants, 3 mutants, 31/32 words, inputs unchanged',flush=True)
    except BaseException as error:
        record.update(status='FAILED',error=str(error));save();raise


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--quick',action='store_true')
    args=parser.parse_args()
    run(args.out.resolve(),args.quick)
