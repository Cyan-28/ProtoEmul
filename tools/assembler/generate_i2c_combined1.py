"""CRC-valid combined I2C / UART images; mutations alter only uploaded code."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]
MUTATIONS = {
    'drive_high': ('ODBIT 0, 8', 'PIN 1, 1, 1'),
    'early_safe': ('SAMPLESHIFT 0', 'SAFE'),
    'restart_stop': ('control: ODBIT 0, 0', 'control: PIN 1, 0, 1'),
    'wrong_shift': ('SHR 1', 'SHR 2'),
    'ack_final': ('ORI 1', 'NOP'),
    'ignore_stretch': ('QUALIFY 1, 1, 1\nSAMPLESHIFT 0', 'NOP\nSAMPLESHIFT 0'),
}


def generate(folder, mutation=None):
    folder.mkdir(parents=True, exist_ok=True)
    source = (ROOT / 'programs/i2c_combined1_proto.asm').read_text(encoding='utf-8')
    if mutation:
        old, new = MUTATIONS[mutation]
        assert source.count(old) == 1
        source = source.replace(old, new)
    uart = (ROOT / 'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    images = []
    for text, ch, bank, tag, period, count, width, lsb in (
        (source, 0, 1, 0x441, 8, 1, 8, False),
        (uart, 1, 1, 0x442, 11, 10, 16, True),
        (source, 0, 0, 0x443, 13, 1, 8, False)):
        _, packed, used = make_image(text, 32, ch, bank, tag, period, count, width, lsb)
        assert used == (32 if ch == 0 else 12)
        images.append(packed)
    (folder / '32.mem').write_bytes(''.join(f'{word:04x}\n' for packed in images
        for word in dev_image.vector_words(packed)).encode('ascii'))
    (folder / '32.json').write_text(json.dumps(images, indent=2)+'\n', encoding='utf-8')
    print(f'Generated combined I2C/UART: depth=32, H=8/13, mutation={mutation}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir', type=Path, required=True)
    parser.add_argument('--mutation', choices=tuple(MUTATIONS))
    args = parser.parse_args()
    generate(args.out_dir, args.mutation)
