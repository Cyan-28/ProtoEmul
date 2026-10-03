"""Compile and run the Python-client/SPI/UART integration with source provenance."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def manifest_sources(name):
    paths = {name}
    for line in (ROOT/name).read_text(encoding='utf-8').splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if line.startswith('-f '):
            paths.update(manifest_sources(line[3:].strip()))
        else:
            if line.startswith('-'):
                raise ValueError('unsupported file-list option: '+line)
            paths.add(line)
    return paths


def run(compiler, runtime, out):
    compiler, runtime, out = compiler.resolve(), runtime.resolve(), out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    # Remove only this runner's prior success records before attempting a new run.
    for name in ('summary.json', 'run-summary.json'):
        (out/name).unlink(missing_ok=True)
    sources = manifest_sources('spi-host-proto.f') | {
        'src/bench/tb_spi_client_bridge.sv', 'tools/host/run_spi_client_rtl.py',
        'tools/host/run_spi_sim_demo.py', 'tools/host/spi_sim.py',
        'tools/host/spi_live_scenario.py',
        'tools/host/spi_client.py', 'tools/host/spi_host.py', 'tools/host/dev_image.py',
        'tools/assembler/proto_asm.py', 'programs/uart_tx_8n1_proto.asm'}
    before = {name:digest(ROOT/name) for name in sorted(sources)}
    env = os.environ.copy()
    if os.name == 'nt':
        env['PATH'] = str(compiler.parent)+';C:/msys64/ucrt64/bin;'+os.environ.get('SystemRoot','C:/Windows')+'/System32'
    simulation = out/'bridge.vvp'
    compile_command = [str(compiler), '-g2012', '-Wall', '-s', 'tb_spi_client_bridge',
                       '-o', str(simulation), '-c', 'spi-host-proto.f',
                       'src/bench/tb_spi_client_bridge.sv']
    with (out/'compile.log').open('w', encoding='utf-8') as log:
        subprocess.run(compile_command, cwd=ROOT, env=env, stdout=log,
                       stderr=subprocess.STDOUT, check=True, timeout=120)
    demo_command = [sys.executable, str(ROOT/'tools/host/run_spi_sim_demo.py'),
                    '--runtime', str(runtime), '--simulation', str(simulation), '--out', str(out)]
    with (out/'demo.log').open('w', encoding='utf-8') as log:
        subprocess.run(demo_command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                       check=True, timeout=1200)
    after = {name:digest(ROOT/name) for name in sorted(sources)}
    if before != after:
        (out/'summary.json').unlink(missing_ok=True)
        raise RuntimeError('sources changed during integration; result not accepted')
    summary = {'result':'PASS', 'source_hashes':before, 'sources_unchanged':True,
               'compile_command':compile_command, 'demo_command':demo_command,
               'compiler_sha256':digest(compiler), 'runtime_sha256':digest(runtime),
               'simulation_sha256':digest(simulation), 'demo_summary_sha256':digest(out/'summary.json')}
    (out/'run-summary.json').write_text(json.dumps(summary, indent=2)+'\n', encoding='utf-8')
    print((out/'demo.log').read_text(encoding='utf-8').strip())
    print(f'PASS source provenance: {len(before)} unchanged input files; {out}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--compiler', type=Path, default=ROOT/'.local-tools/iverilog/ucrt64/bin/iverilog.exe')
    parser.add_argument('--runtime', type=Path, default=ROOT/'.local-tools/iverilog/ucrt64/bin/vvp.exe')
    parser.add_argument('--out', type=Path, default=ROOT/'build/spi-client-rtl')
    args = parser.parse_args()
    run(args.compiler, args.runtime, args.out)
