"""Negative controls for saved-report inspection; fixtures are not physical runs."""
import importlib.util
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('physical_report', ROOT/'inspect-cmos5l.py')
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)
baseline = ROOT/'build/cmos5l-preflight/template/src/runs/local_20261002T113110Z'
out = ROOT/'build/cmos5l-preflight/report-fixtures'
assert report.inspect(baseline)['verdict'] == 'SAVED_CHECKS_PASS_WITH_SKIPS'
config = json.loads((baseline/'resolved.json').read_text())
sta = next(baseline.glob('*-openroad-stapostpnr'))


def fixture(name, include_sta):
    dest = out/name
    files = ['resolved.json', 'flow.log', 'final/metrics.json']
    if include_sta:
        files += [str((sta/'state_out.json').relative_to(baseline))]
        files += [str((sta/corner/file).relative_to(baseline))
                  for corner in config['STA_CORNERS'] for file in ['ws.min.rpt','ws.max.rpt']]
    for name in files:
        p = dest/name
        p.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(baseline/name,p)
    return dest


stale = fixture('inherited-metrics-only',False)
assert report.inspect(stale)['verdict'] == 'INCOMPLETE'
negative = fixture('negative-hold',True)
corner = config['STA_CORNERS'][0]
(negative/sta.name/corner/'ws.min.rpt').write_text(corner+': -0.01\n',encoding='utf-8')
key = 'timing__hold__ws__corner:'+corner
for name in ['final/metrics.json',sta.name+'/state_out.json']:
    p = negative/name
    data = json.loads(p.read_text())
    metrics = data if name.startswith('final') else data['metrics']
    metrics[key] = -0.01
    p.write_text(json.dumps(data)+'\n',encoding='utf-8')
assert report.inspect(negative)['verdict'] == 'CHECKS_FAILED'
inconsistent = fixture('stale-aggregate',True)
(inconsistent/sta.name/corner/'ws.min.rpt').write_text(corner+': -0.01\n',encoding='utf-8')
assert report.inspect(inconsistent)['verdict'] == 'INCOMPLETE'
result={'baseline':'PASS_WITH_SKIPS','negative_controls':{
    'inherited_metrics_without_post_route_reports':'INCOMPLETE',
    'negative_corner_hold':'CHECKS_FAILED',
    'stale_aggregate_disagrees_with_report':'INCOMPLETE'}}
(out/'result.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
print('PASS saved-report checker: real template plus 3 negative controls')
