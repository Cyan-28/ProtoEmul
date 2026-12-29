"""Check explicit latch/clock reports from the three-corner CMOS5L audit."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

CORNERS = ('nom_fast_1p32V_m40C', 'nom_slow_1p08V_125C', 'nom_typ_1p20V_25C')


def paths_summary(report, kind):
    checks = report['checks']
    endpoints = {p['endpoint'] for p in checks}
    if len(checks) != 2048 or len(endpoints) != 2048:
        raise ValueError('Expected one timing path to each of 2048 latch data pins')
    for p in checks:
        if p['path_type'] != kind or not p['endpoint'].endswith('/D'):
            raise ValueError('Unexpected endpoint or path type')
        if not p.get('source_clock') or not p.get('target_clock'):
            raise ValueError('Latch timing path has no launch/capture clock')
        if not math.isfinite(p['slack']):
            raise ValueError('Non-finite latch slack')
    worst = min(checks, key=lambda p: p['slack'])
    # OpenSTA JSON uses SI seconds, regardless of report display units.
    return endpoints, {'paths':len(checks), 'worst_slack_ns':worst['slack'] * 1e9,
                       'worst_endpoint':worst['endpoint']}


def clock_summary(text):
    result = {}
    for block in re.split(r'(?=^Startpoint:|^Pin:)', text, flags=re.M):
        name = None
        if 'clock gating-check end-point' in block:
            name = 'gating_hold' if 'Path Type: min' in block else 'gating_setup'
        elif 'recovery check against' in block:
            name = 'recovery'
        elif 'removal check against' in block:
            name = 'removal'
        elif 'Check: sequential_clock_pulse_width' in block:
            name = 'pulse_width'
        if name:
            match = re.search(r'^\s*([-+\d.eE]+)\s+slack \((MET|VIOLATED)\)',block,re.M)
            if not match or not math.isfinite(float(match[1])):
                raise ValueError('Missing clock-check slack: '+name)
            result[name] = min(result.get(name, math.inf), float(match[1]))
    if set(result) != {'gating_hold','gating_setup','recovery','removal','pulse_width'}:
        raise ValueError('Clock checks are absent; empty reports do not establish coverage')
    return result


def inspect(folder):
    folder = Path(folder)
    evidence, missing, failures, corners = {}, [], [], {}

    def read(path):
        raw = path.read_bytes()
        evidence[str(path.relative_to(folder))] = hashlib.sha256(raw).hexdigest()
        return raw.decode('utf-8-sig').replace('\r\n','\n')

    summary = json.loads(read(folder/'summary.json'))
    if summary['status'] != 'COMPLETED' or not summary.get('checkpoint_inputs_unchanged'):
        missing.append('Completed three-corner audit with unchanged checkpoint inputs')
    for corner in CORNERS:
        run = folder/corner/'run'
        entry = summary['corners'].get(corner, {})
        if entry.get('exit_code') != 0:
            missing.append('Native STA exit zero: '+corner)
            continue
        try:
            inv = read(run/'latch-inventory.rpt')
            for field in ('mapped_latches','recognized_latch_data_pins','recognized_latch_clock_pins'):
                if not re.search(r'^'+field+r' 2048$',inv,re.M):
                    raise ValueError('Incomplete latch inventory: '+field)
            if f'corner {corner}\n' not in inv:
                raise ValueError('Wrong corner in latch inventory')
            endpoints = None
            data = {}
            for label,kind in [('setup','max'),('hold','min')]:
                pins, values = paths_summary(json.loads(read(run/f'latch-{label}.json')),kind)
                if endpoints is not None and pins != endpoints:
                    raise ValueError('Setup/hold endpoint sets differ')
                endpoints = pins
                data[label] = values
                if values['worst_slack_ns'] < 0:
                    failures.append(f'{corner}: negative latch {label} slack')
            data['clock_slack_ns'] = clock_summary(read(run/'clock-checks.rpt'))
            if min(data['clock_slack_ns'].values()) < 0:
                failures.append(corner+': negative clock-check slack')
            violations = read(run/'clock-violations.rpt').strip()
            if 'VIOLATED' in violations:
                failures.append(corner+': clock-check violations')
            elif violations != 'No paths found.':
                raise ValueError('Unrecognized clock-violation report')
            # These counts remain decision-relevant even when latch timing passes.
            metrics = json.loads(read(run/'or_metrics_out.json'))
            data['electrical_violations'] = {
                name:metrics[f'design__max_{name}_violation__count__corner:{corner}']
                for name in ('slew','cap','fanout')}
            corners[corner] = data
        except (OSError, ValueError, KeyError, TypeError) as error:
            missing.append(f'{corner}: {error}')
    verdict = 'INCOMPLETE' if missing else 'CHECKS_FAILED' if failures else 'ESTIMATED_LATCH_CHECKS_PASS'
    return dict(verdict=verdict, missing=missing, failures=failures, corners=corners,
                evidence_sha256=evidence, scope='Estimated global-route parasitics; explicit latch and clock checks only. '
                'Not final extracted timing, electrical clearance, asynchronous-reset safety or physical signoff.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('--out',type=Path)
    args = parser.parse_args()
    result = inspect(args.folder)
    if args.out:
        args.out.write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    print(result['verdict'])
    for corner,data in result['corners'].items():
        print(corner, 'latch setup/hold ns:',data['setup']['worst_slack_ns'],data['hold']['worst_slack_ns'],
              'electrical violations:',data['electrical_violations'])
    print('Missing:',result['missing'],'Failures:',result['failures'])
    raise SystemExit(0 if result['verdict']=='ESTIMATED_LATCH_CHECKS_PASS' else 2)
