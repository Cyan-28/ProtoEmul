"""Resume the saved post-antenna routing snapshot in a retained Docker container.

This starts a fresh DRT search using saved geometry, not an exact iteration replay.
The native volume and stopped container remain available for diagnosis. Collecting
exports evidence; native exit zero is not physical signoff.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent
BASE = ROOT / 'build/cmos5l-preflight'
MOUNT = '/work/build/cmos5l-preflight'
IMAGE = 'ghcr.io/librelane/librelane@sha256:d109140b8f17fc54f4fca998beb8124f4949404ec52e339eebd2250854a18b5a'
VOLUME = 'hwjane-cmos5l-work-0ccfe201a9c6b635'
FROM = 'route_20261004T100824Z'
RECORD = BASE / 'snapshot-recovery.json'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + '\n', encoding='utf-8')


def docker(*args):
    return subprocess.run(['docker', *args], check=True, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=120).stdout.strip()


def start():
    if RECORD.exists():
        raise ValueError('Recovery record exists; collect it or archive it before another attempt')
    if docker('ps', '--filter', 'name=hwjane-cmos5l-', '--format', '{{.Names}}'):
        raise ValueError('A CMOS5L container is already running')
    previous = json.loads((BASE / 'reroute-result.json').read_text())
    if previous['run_tag'] != FROM or previous['export_exit_code'] != 0:
        raise ValueError('Expected exported interrupted run is missing')
    for name, digest in previous['source_hashes'].items():
        if sha(ROOT / name) != digest:
            raise ValueError('RTL differs from interrupted run: ' + name)

    tag = 'snapshot_' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    run_rel = f'full-chip/src/runs/{FROM}'
    step_rel = run_rel + '/05-openroad-detailedrouting'
    state_rel = step_rel + '/state_in.json'
    snapshot_rel = step_rel + '/drt_iter5.odb'
    state = json.loads((BASE / state_rel).read_text())
    # DRT consumes ODB; all geometry/netlist views must be regenerated from it.
    state = {k: v for k, v in state.items() if k in ('json_h', 'vh', 'sdc')}
    state.update(odb=MOUNT + '/' + snapshot_rel, metrics={})
    resolved = json.loads((BASE / run_rel / 'resolved.json').read_text())
    config_rel = 'full-chip/src/config_merged.json'
    config = json.loads((BASE / config_rel).read_text())
    overrides = dict(OPENROAD_THREADS=1, STA_THREADS=1, DRT_SAVE_SNAPSHOTS=True,
                     DRT_SAVE_DRC_REPORT_ITERS=1, RUN_POST_GRT_DESIGN_REPAIR=True,
                     PNR_CORNERS=resolved['STA_CORNERS'], RSZ_CORNERS=resolved['STA_CORNERS'])
    config.update(overrides)
    hashes = {p: sha(BASE / p) for p in (state_rel, snapshot_rel, config_rel, run_rel + '/resolved.json')}
    for value in state.values():
        if isinstance(value, str) and value.startswith(MOUNT + '/'):
            p = value.removeprefix(MOUNT + '/')
            hashes[p] = sha(BASE / p)
    # Check the complete original native bundle, including staged RTL and PDK DEF.
    hashes.update(json.loads((BASE / 'native-inputs.json').read_text())['files'])
    inputs = BASE / ('recovery-inputs-' + tag)
    inputs.mkdir()
    save(inputs / 'state.json', state)
    save(inputs / 'config.json', config)
    save(inputs / 'hashes.json', hashes)
    stage = '''import pathlib,hashlib,json,shutil,sys
base=pathlib.Path('/native')
inputs=pathlib.Path('/inputs')
for name,digest in json.loads((inputs/'hashes.json').read_text()).items():
    if hashlib.sha256((base/name).read_bytes()).hexdigest()!=digest:
        raise ValueError('Native input changed: '+name)
dst=base/'full-chip/src'
tag=sys.argv[1]
for kind in ('config','state'):
    target=dst/(tag+'-'+kind+'.json')
    if target.exists(): raise ValueError('Refusing to overwrite '+str(target))
    shutil.copyfile(inputs/(kind+'.json'),target)
print('PASS native input verification and snapshot staging')
'''
    (inputs / 'stage.py').write_text(stage, encoding='utf-8')
    print(docker('run', '--rm', '--mount', f'type=bind,source={inputs},target=/inputs,readonly',
                 '--mount', f'type=volume,source={VOLUME},target=/native',
                 IMAGE, 'python', '/inputs/stage.py', tag), flush=True)
    name = 'hwjane-cmos5l-' + tag.lower()
    command = ['run', '-d', '--name', name, '--memory=1600m', '--memory-swap=2400m',
               '--mount', f'type=volume,source={VOLUME},target={MOUNT}',
               '--mount', 'type=volume,source=hwjane-cmos5l-pdk-2bbec755,target=/pdk,readonly',
               '-e', 'CI=1', IMAGE, 'python', '-m', 'librelane', '--pdk-root', '/pdk',
               '--pdk', 'ihp-sg13cmos5l', '--manual-pdk', '--jobs', '1', '--run-tag', tag,
               '--hide-progress-bar', '--from', 'OpenROAD.DetailedRouting',
               '--with-initial-state', f'{MOUNT}/full-chip/src/{tag}-state.json',
               f'{MOUNT}/full-chip/src/{tag}-config.json']
    record = dict(status='PREPARED', run_tag=tag, from_run=FROM, image=IMAGE, container=name,
                  workspace_volume=VOLUME, snapshot=snapshot_rel, native_input_hashes=hashes,
                  source_hashes=previous['source_hashes'], overrides=overrides,
                  runner_sha256=sha(Path(__file__)), command=['docker', *command],
                  prepared_input_hashes={p.name: sha(p) for p in inputs.iterdir()},
                  memory_limit_mib=1600, memory_plus_swap_limit_mib=2400,
                  scope='Fresh routing search from saved geometry; final checks still required')
    save(RECORD, record)
    record.update(container_id=docker(*command), status='RUNNING')
    save(RECORD, record)
    print('Started', tag, 'in retained container', name)


def collect():
    record = json.loads(RECORD.read_text())
    state = json.loads(docker('inspect', '--format', '{{json .State}}', record['container']))
    record['container_state'] = state
    record['status'] = 'RUNNING' if state['Running'] else 'EXITED'
    save(RECORD, record)
    print(json.dumps(state, indent=2))
    if state['Running'] or record.get('export_exit_code') == 0:
        return
    tag = record['run_tag']
    relative = f'full-chip/src/runs/{tag}'
    if (BASE / relative).exists():
        raise ValueError('Host export directory exists; refusing to merge evidence')
    export = "import shutil,sys; shutil.copytree('/native/'+sys.argv[1],'/host/'+sys.argv[1])"
    docker('run', '--rm', '--mount', f'type=volume,source={VOLUME},target=/native,readonly',
           '--mount', f'type=bind,source={BASE},target=/host', IMAGE, 'python', '-c', export, relative)
    record['export_exit_code'] = 0
    record['exit_code'] = state['ExitCode']
    record['sources_unchanged'] = all(sha(ROOT / p) == h for p, h in record['source_hashes'].items())
    save(RECORD, record)
    print('Exported', tag, '; exit', state['ExitCode'], '; OOMKilled', state['OOMKilled'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--collect', action='store_true')
    args = parser.parse_args()
    collect() if args.collect else start()
