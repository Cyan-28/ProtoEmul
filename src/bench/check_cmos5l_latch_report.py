"""Fault controls for the latch report inspector; no physical pass is simulated."""
import importlib.util
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('latch_report', ROOT/'inspect-cmos5l-latches.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
OUT = ROOT/'build/cmos5l-preflight/latch-report-fixtures'
OUT.mkdir(exist_ok=True)
clock = (ROOT/'build/cmos5l-preflight/repaired-latch-corners/nom_fast_1p32V_m40C/run/clock-checks.rpt').read_text()
baseline = OUT/'baseline'
baseline.mkdir(exist_ok=True)
summary = dict(status='COMPLETED', checkpoint_inputs_unchanged=True,
               corners={c:dict(exit_code=0) for c in mod.CORNERS})
(baseline/'summary.json').write_text(json.dumps(summary))
for corner in mod.CORNERS:
    run = baseline/corner/'run'
    run.mkdir(parents=True,exist_ok=True)
    (run/'latch-inventory.rpt').write_text(f'corner {corner}\nmapped_latches 2048\n'
        'recognized_latch_data_pins 2048\nrecognized_latch_clock_pins 2048\n')
    for label,kind in [('setup','max'),('hold','min')]:
        checks = [dict(endpoint=f'latch{i}/D',path_type=kind,source_clock='clk',
                       target_clock='clk',slack=1e-9) for i in range(2048)]
        (run/f'latch-{label}.json').write_text(json.dumps(dict(checks=checks)))
    (run/'clock-checks.rpt').write_text(clock)
    (run/'clock-violations.rpt').write_text('No paths found.\n')
    (run/'or_metrics_out.json').write_text(json.dumps({
        f'design__max_{kind}_violation__count__corner:{corner}':0 for kind in ('slew','cap','fanout')}))
assert mod.inspect(baseline)['verdict']=='ESTIMATED_LATCH_CHECKS_PASS'
for case,expected in [('missing_endpoint','INCOMPLETE'),('unclocked','INCOMPLETE'),
                      ('negative_hold','CHECKS_FAILED'),('missing_pulse','INCOMPLETE')]:
    folder = OUT/case
    shutil.copytree(baseline,folder,dirs_exist_ok=True)
    run = folder/mod.CORNERS[0]/'run'
    path = run/'latch-hold.json'
    report = json.loads(path.read_text())
    if case=='missing_endpoint': report['checks'].pop()
    elif case=='unclocked': report['checks'][0]['target_clock']=''
    elif case=='negative_hold': report['checks'][0]['slack']=-1e-12
    else:
        (run/'clock-checks.rpt').write_text(clock.split('Pin:')[0])
    path.write_text(json.dumps(report))
    assert mod.inspect(folder)['verdict']==expected,case
print('PASS latch-report inspector: complete fixture plus 4 failure controls')
