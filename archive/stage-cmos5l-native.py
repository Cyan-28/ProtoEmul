"""Package only checkpoint/config dependencies for a Linux-native routing workspace."""
import argparse
import hashlib
import json
from pathlib import Path
import tarfile

ROOT = Path(__file__).resolve().parent
BASE = ROOT/'build/cmos5l-preflight'
PREFIX = '/work/build/cmos5l-preflight/'


def stage(from_run):
    run = BASE/'full-chip/src/runs'/from_run
    config_file = BASE/'full-chip/src/config_merged.json'
    state_file = run/'43-openroad-stamidpnr-3/state_out.json'
    resolved_file = run/'resolved.json'
    paths = {config_file, state_file, resolved_file}

    def collect(value):
        if isinstance(value, dict):
            for key,item in value.items():
                if key != 'metrics':collect(item)
        elif isinstance(value, list):
            for item in value:collect(item)
        elif isinstance(value,str) and value.startswith(PREFIX):
            path = (BASE/value.removeprefix(PREFIX)).resolve()
            if not path.is_relative_to(BASE.resolve()) or not path.exists():
                raise ValueError('Invalid checkpoint/config path: '+value)
            if path.is_file():paths.add(path)
    for file in (resolved_file,state_file):collect(json.loads(file.read_text()))
    # Relative design config paths resolve inside full-chip/src in the container.
    config=json.loads(config_file.read_text())
    for key in ('VERILOG_FILES','LINTER_VLTS','FP_DEF_TEMPLATE'):
        values=config.get(key,[])
        if isinstance(values,str):values=[values]
        for value in values:
            if not value.startswith('dir::'):raise ValueError('Unexpected design input: '+value)
            path=(config_file.parent/value.removeprefix('dir::')).resolve()
            if not path.is_relative_to(BASE.resolve()) or not path.is_file():raise ValueError(path)
            paths.add(path)
    hashes={path.relative_to(BASE).as_posix():hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(paths)}
    for name,digest in hashes.items():
        if name.startswith('full-chip/src/') and '/runs/' not in name and name.endswith(('.v','.vlt')):
            source=ROOT/name.removeprefix('full-chip/')
            if hashlib.sha256(source.read_bytes()).hexdigest()!=digest:raise ValueError('Staged RTL differs: '+name)
    bundle_id=hashlib.sha256(json.dumps(hashes,sort_keys=True).encode()).hexdigest()[:16]
    archive=BASE/f'native-inputs-{bundle_id}.tar'
    with tarfile.open(archive,'w') as tar:
        for name in sorted(hashes):tar.add(BASE/name,arcname=name,recursive=False)
    for name,digest in hashes.items():
        if hashlib.sha256((BASE/name).read_bytes()).hexdigest()!=digest:raise ValueError('Input changed: '+name)
    record={'from_run':from_run,'archive':str(archive),'archive_sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),
            'volume':'hwjane-cmos5l-work-'+bundle_id,'files':hashes,'sources_unchanged':True}
    (BASE/'native-inputs.json').write_text(json.dumps(record,indent=2)+'\n',encoding='utf-8')
    print(f'Packaged {len(hashes)} unchanged files, {archive.stat().st_size} bytes, volume {record["volume"]}')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--from-run',default='local_20261002T114149Z')
    args=parser.parse_args()
    stage(args.from_run)
