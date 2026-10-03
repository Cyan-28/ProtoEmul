"""Stage local CMOS5L builds without changing production RTL or Claude's flow files."""
from pathlib import Path
import hashlib
import json
import shutil

ROOT = Path(__file__).resolve().parent
OUT = ROOT / 'build/cmos5l-preflight'
sources = (ROOT / 'programmable-proto.f').read_text().splitlines() + [
    'src/prototype/pe_spi_transport.v', 'src/prototype/pe_spi_host.v',
    'src/prototype/pe_spi_programmable_proto.v', 'src/tt_um_hsyad_protocol_emulator.v']


def copy(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)


for name in ('template', 'full-chip'):
    destination = OUT / name
    if (destination / 'runs').exists() or (destination / 'src/runs').exists():
        raise SystemExit(f'Refusing to overwrite a prior physical run in {destination}')
    shutil.copytree(OUT / 'tt-support-tools', destination / 'tt', dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns('.git', '__pycache__'))
    if name == 'full-chip':
        for source in sources:
            copy(ROOT / source, destination / source)
        copy(ROOT / 'info.yaml', destination / 'info.yaml')
        copy(ROOT / 'src/cmos5l_intentional_storage.vlt', destination / 'src/cmos5l_intentional_storage.vlt')
        # Full-chip timing and tool settings; template smoke config is unchanged.
        config = json.loads((OUT / 'template/src/config.json').read_text())
        config['CLOCK_PERIOD'] = 100  # 10 MHz candidate, not a timing claim.
        # LibreLane 3.1.0.dev3 stringifies None before testing its thread fallback.
        # An explicit value avoids '-threads None'; cap concurrency for the 2 GiB VM.
        config['OPENROAD_THREADS'] = 2
        config['LINTER_VLTS'] = ['dir::cmos5l_intentional_storage.vlt']
        (destination / 'src/config.json').write_text(json.dumps(config, indent=2)+'\n')
    # These are the fields emitted by the pinned Project.create_user_config().
    # Config generation uses only the standard library; the installed native
    # Yosys and wrapper test check integration instead of tt_tool's yowasp check.
    tiles = '1x1' if name == 'template' else '6x4'
    tile_lines = (destination / 'tt/tech/ihp-sg13cmos5l/tile_sizes.yaml').read_text().splitlines()
    die_area = next(line.split(':', 1)[1].strip().strip('"')
                    for line in tile_lines if line.startswith(tiles+':'))
    user = {
        'DESIGN_NAME': 'tt_um_example' if name == 'template' else 'tt_um_hsyad_protocol_emulator',
        'VERILOG_FILES': ['dir::project.v'] if name == 'template' else
                         ['dir::'+s.removeprefix('src/') for s in sources],
        'DIE_AREA': die_area,
        'FP_DEF_TEMPLATE': f'dir::../tt/tech/ihp-sg13cmos5l/def/tt_block_{tiles}_pgvdd.def',
        'VDD_PIN': 'VPWR', 'GND_PIN': 'VGND', 'RT_MAX_LAYER': 'Metal4',
    }
    (destination / 'src/user_config.json').write_text(json.dumps(user, indent=2)+'\n')
    config = json.loads((destination / 'src/config.json').read_text())
    config.update(user)
    (destination / 'src/config_merged.json').write_text(json.dumps(config, indent=2)+'\n')

hashes = {p: hashlib.sha256((ROOT/p).read_bytes()).hexdigest()
          for p in sources + ['info.yaml', 'prepare-cmos5l.py', 'run-cmos5l-local.sh',
                              'run-cmos5l-physical.ps1','src/cmos5l_intentional_storage.vlt']}
(OUT / 'staged-source-hashes.json').write_text(json.dumps(hashes, indent=2)+'\n')
(OUT / 'pdk/ihp-sg13cmos5l/SOURCES').write_text(
    'IHP-Open-PDK 2bbec755dc67ca3db0261c3d6163e15735d66710\n')
print('Staged unmodified template and full-chip sources; source digests recorded.')
