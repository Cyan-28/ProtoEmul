"""Inspect saved physical checks; never use inherited timing as fresh signoff STA."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re


def inspect(run):
    run = Path(run).resolve()
    evidence = {}
    missing, failures = [], []

    def read(path):
        raw = path.read_bytes()
        evidence[str(path.relative_to(run))] = hashlib.sha256(raw).hexdigest()
        return raw.decode('utf-8-sig')

    config = json.loads(read(run/'resolved.json'))
    flow = read(run/'flow.log') if (run/'flow.log').exists() else ''
    complete = 'Flow complete.' in flow.splitlines()
    if not complete:
        missing.append('Flow complete marker')
    metrics_path = run/'final/metrics.json'
    metrics = json.loads(read(metrics_path)) if metrics_path.exists() else {}
    if not metrics:
        missing.append('final/metrics.json')
    required = ['route__drc_errors', 'route__antenna_violation__count',
                'magic__drc_error__count', 'magic__illegal_overlap__count',
                'design__lvs_error__count', 'design__power_grid_violation__count']
    physical = {key:metrics.get(key) for key in required}
    for key,value in physical.items():
        if value is None:
            missing.append(key)
        elif value != 0:
            failures.append(f'{key} = {value}')

    # This directory is produced after RC extraction. Earlier state_out.json files
    # accumulate metrics from previous stages and cannot establish fresh corners.
    stages = sorted(run.glob('*-openroad-stapostpnr'))
    sta = stages[-1] if stages else None
    post_metrics = {}
    if sta is None or not (sta/'state_out.json').exists():
        missing.append('completed OpenROAD.STAPostPNR')
    else:
        post_metrics = json.loads(read(sta/'state_out.json')).get('metrics', {})
    corners = config.get('STA_CORNERS', [])
    if not corners:
        missing.append('configured STA corners')
    timing = {}
    for corner in corners:
        values = {}
        for kind,filename in [('setup','ws.max.rpt'), ('hold','ws.min.rpt')]:
            path = sta/corner/filename if sta else None
            value = None
            if path and path.exists():
                match = re.search(r'^'+re.escape(corner)+r':\s*([^\s]+)\s*$', read(path), re.M)
                if match:
                    try:
                        value = float(match[1])
                    except ValueError:
                        pass
            if value is None or not math.isfinite(value):
                missing.append(f'fresh {kind} report: {corner}')
                value = None
            else:
                for label,source in [('final',metrics), ('post-STA',post_metrics)]:
                    aggregate = source.get(f'timing__{kind}__ws__corner:{corner}')
                    if aggregate is None or not math.isclose(value, aggregate, abs_tol=1e-6):
                        missing.append(f'{label} metrics matching fresh {kind}: {corner}')
                if value < 0:
                    failures.append(f'{corner} {kind} slack = {value} ns')
            values[kind+'_slack_ns'] = value
        for kind in ['max_slew', 'max_cap']:
            key = f'design__{kind}_violation__count__corner:{corner}'
            value = metrics.get(key)
            if value is None:
                missing.append(key)
            elif value != 0:
                failures.append(f'{key} = {value}')
        timing[corner] = values

    skipped = re.findall(r"Skipping step '([^']+)'", flow)
    verdict = ('INCOMPLETE' if missing else 'CHECKS_FAILED' if failures else
               'SAVED_CHECKS_PASS_WITH_SKIPS' if skipped else 'SAVED_CHECKS_PASS')
    return {'run':str(run), 'design':config.get('DESIGN_NAME'), 'verdict':verdict,
            'flow_complete':complete, 'missing':missing, 'failures':failures,
            'physical_metrics':physical, 'fresh_post_route_timing':timing,
            'active_stdcell_area_um2':metrics.get('design__instance__area__stdcell'),
            'skipped_steps':skipped, 'evidence_sha256':evidence,
            'scope':'Saved artifacts only; not a native-exit, CDC, electrical or submission-precheck certification.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('run', type=Path)
    parser.add_argument('--out', type=Path)
    args = parser.parse_args()
    report = inspect(args.run)
    encoded = json.dumps(report, indent=2)+'\n'
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(encoded, encoding='utf-8')
    print(report['verdict'])
    print('Missing:', len(report['missing']), 'Failures:', len(report['failures']))
    if report['skipped_steps']:
        print('Skipped:', ', '.join(report['skipped_steps']))
    # Distinguish incomplete/failed physical evidence from a passing saved report.
    raise SystemExit(0 if report['verdict'].startswith('SAVED_CHECKS_PASS') else 2)
