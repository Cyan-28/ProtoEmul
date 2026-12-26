"""Recheck a saved routed-guide checkpoint at each PVT corner; not extracted STA."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent
BASE = ROOT/'build/cmos5l-preflight'
CONTAINER_BASE = '/work/build/cmos5l-preflight'
IMAGE = 'ghcr.io/librelane/librelane@sha256:d109140b8f17fc54f4fca998beb8124f4949404ec52e339eebd2250854a18b5a'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(container, from_run, out, step='43-openroad-stamidpnr-3', extra_tcl=None,
        memory_mib=None):
    source = BASE/'full-chip/src/runs'/from_run
    checkpoint = source/step/'state_out.json'
    config_path = source/step/'config.json'
    resolved = json.loads((source/'resolved.json').read_text())
    config = json.loads(config_path.read_text())
    out = out.resolve()
    if not out.is_relative_to(BASE.resolve()):
        raise ValueError('Output must be inside the mounted build/cmos5l-preflight directory')
    if out.exists():
        raise ValueError('Use a fresh output directory to preserve earlier audit evidence')
    out.mkdir(parents=True)
    hashes = {str(checkpoint.relative_to(BASE)):sha(checkpoint),
              str(config_path.relative_to(BASE)):sha(config_path)}
    extra_staged = None
    if extra_tcl:
        extra_staged = out/'extra-corner.tcl'
        extra_staged.write_bytes(extra_tcl.read_bytes())
        hashes[str(extra_staged.relative_to(BASE))] = sha(extra_staged)
    state = json.loads(checkpoint.read_text())

    def collect(value):
        if isinstance(value, dict):
            for key,item in value.items():
                if key != 'metrics':
                    collect(item)
        elif isinstance(value, list):
            for item in value:
                collect(item)
        elif isinstance(value, str) and value.startswith(CONTAINER_BASE+'/'):
            path = (BASE/value.removeprefix(CONTAINER_BASE+'/')).resolve()
            if not path.is_relative_to(BASE.resolve()):
                raise ValueError('Checkpoint path escapes the mounted build directory')
            hashes[str(path.relative_to(BASE))] = sha(path)
    collect(state)
    results = {}
    record = {'scope':'Estimated parasitics from the saved global-route checkpoint; not final extracted timing',
              'from_run':from_run,'checkpoint_input_sha256':hashes,'corners':results,
              'checkpoint_step':step,'memory_limit_mib':memory_mib,
              'runner_sha256':sha(Path(__file__)),'image':IMAGE,'status':'RUNNING'}

    def save():
        (out/'summary.json').write_text(json.dumps(record,indent=2)+'\n',encoding='utf-8')

    for corner in resolved['STA_CORNERS']:
        folder = out/corner
        folder.mkdir()
        corner_config = dict(config)
        corner_config.update(DEFAULT_CORNER=corner, PNR_CORNERS=[corner], OPENROAD_THREADS=1)
        if extra_staged:
            corner_config['STA_EXTRA_CORNER_TCL_FILE'] = CONTAINER_BASE+'/'+extra_staged.relative_to(BASE).as_posix()
        config_file = folder/'config.json'
        config_file.write_text(json.dumps(corner_config,indent=2)+'\n',encoding='utf-8')
        mapped = CONTAINER_BASE+'/'+folder.relative_to(BASE).as_posix()
        # Stage the config before mounting it in a fresh, single-step container.
        # The step loader resolves design_dir='.'. Bound the remote process group
        # as well as the local Docker client; never restart another container.
        command = ['docker','run','--rm','--name',container,
                   '--mount',f'type=bind,source={BASE},target={CONTAINER_BASE}',
                   '--mount','type=volume,source=hwjane-cmos5l-pdk-2bbec755,target=/pdk,readonly',
                   '--workdir',mapped,'-e','CI=1',IMAGE,
                   'timeout','--kill-after=10s','300s','python','-m','librelane.steps','run',
                   '--id','OpenROAD.STAMidPNR','--config',mapped+'/config.json',
                   '--state-in',CONTAINER_BASE+'/'+checkpoint.relative_to(BASE).as_posix(),
                   '--output',mapped+'/run','--pdk-root','/pdk']
        if memory_mib:
            command[2:2] = [f'--memory={memory_mib}m', f'--memory-swap={memory_mib}m']
        results[corner] = {'command':command,'config_sha256':sha(config_file),'status':'RUNNING'}
        save()
        try:
            with (folder/'execution.log').open('w',encoding='utf-8') as log:
                process = subprocess.run(command,stdout=log,stderr=subprocess.STDOUT,timeout=360)
        except subprocess.TimeoutExpired:
            results[corner]['status'] = 'TOOL_TIMEOUT'
            record['status'] = 'TOOL_TIMEOUT'
            save()
            raise
        results[corner].update(exit_code=process.returncode,status='EXITED')
        save()
        if process.returncode:
            record['status'] = 'TOOL_FAILED'
            save()
            raise RuntimeError(f'{corner} STA failed; inspect {folder}/execution.log')
        metrics = json.loads((folder/'run/or_metrics_out.json').read_text())
        setup = metrics[f'timing__setup__ws__corner:{corner}']
        hold = metrics[f'timing__hold__ws__corner:{corner}']
        results[corner].update(setup_slack_ns=setup,hold_slack_ns=hold,
            fresh_metrics=metrics,metrics_sha256=sha(folder/'run/or_metrics_out.json'))
        save()
        print(f'{corner}: estimated setup {setup:.6f} ns, hold {hold:.6f} ns',flush=True)
    for name,digest in hashes.items():
        if sha(BASE/name) != digest:
            raise RuntimeError('Checkpoint input changed during audit: '+name)
    record.update(status='COMPLETED',checkpoint_inputs_unchanged=True)
    save()
    print('Completed all corner analyses; this does not certify physical timing closure.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--container',default='hwjane-cmos5l-corner-audit')
    parser.add_argument('--from-run',default='local_20261002T114149Z')
    parser.add_argument('--out',type=Path,default=BASE/'checkpoint-corners')
    parser.add_argument('--step',default='43-openroad-stamidpnr-3')
    parser.add_argument('--extra-tcl',type=Path)
    parser.add_argument('--memory-mib',type=int,choices=range(256,1025))
    args = parser.parse_args()
    run(args.container,args.from_run,args.out,args.step,args.extra_tcl,args.memory_mib)
