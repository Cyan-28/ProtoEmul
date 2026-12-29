"""One-shot recovery, peer UART, and a functional I2C-read successor image."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]
MUTATIONS = {
    'drive_high': ('PIN 2, 0, 0\nQUALIFY 1, 1, 3\nPIN 2, 0, 2',
                   'PIN 2, 2, 2\nQUALIFY 1, 1, 3\nPIN 2, 0, 2'),
    'early_safe': ('LOOP pulse', 'SAFE'),
    'eight_clocks': ('SETLOOP 9', 'SETLOOP 8'),
    'ten_clocks': ('SETLOOP 9', 'SETLOOP 10'),
    'ignore_stretch': ('QUALIFY 1, 1, 3\nPIN 2, 0, 2', 'NOP\nPIN 2, 0, 2'),
    'unsafe_failure': ('JBIT 0, 0, park', 'JBIT 0, 0, 25'),
    'omit_stop': ('PIN 1, 0, 1\nQUALIFY 1, 0, 3', 'NOP\nQUALIFY 1, 0, 3'),
}


def generate(folder, mutation=None, depth=48):
    """Depth 32 holds the recovery program alone, which is all the SPI host bench needs."""
    folder.mkdir(parents=True, exist_ok=True)
    recovery = (ROOT/'programs/i2c_bus_clear_proto.asm').read_text(encoding='utf-8')
    if mutation:
        old, new = MUTATIONS[mutation]
        assert recovery.count(old) == 1
        recovery = recovery.replace(old, new)
    uart = (ROOT/'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    successor = (ROOT/'programs/i2c_read1_proto.asm').read_text(encoding='utf-8')
    # Bench-only FIFO priming through real instructions, not forced internal state.
    fill = 'MOVI 0xaa\nPUSH\nPUSH\nPUSH\nPUSH\nSAFE\npark: JMP park\n'
    images = []
    plan = (
        (recovery, 0, 1, 0x451, 8, 1, 8, False, 27),
        (uart, 1, 1, 0x452, 11, 10, 16, True, 12),
        (successor, 0, 0, 0x453, 8, 1, 8, False, 32),
        (recovery, 0, 1, 0x454, 13, 1, 8, False, 27),
        (successor, 0, 0, 0x455, 13, 1, 8, False, 32),
        (fill, 0, 1, 0x456, 8, 1, 8, False, 7),
        (recovery, 0, 0, 0x457, 8, 1, 8, False, 27),
        (successor, 0, 1, 0x458, 8, 1, 8, False, 32))
    if depth == 32:
        plan = plan[:1]
    for text, ch, bank, tag, period, count, width, lsb, used_expected in plan:
        _, packed, used = make_image(text, depth, ch, bank, tag, period, count, width, lsb)
        assert used == used_expected
        images.append(packed)
    (folder/f'{depth}.mem').write_bytes(''.join(f'{word:04x}\n' for packed in images
        for word in dev_image.vector_words(packed)).encode('ascii'))
    (folder/f'{depth}.json').write_text(json.dumps(images, indent=2)+'\n', encoding='utf-8')
    print(f'Generated recovery/UART/read-successor: depth={depth}, P=8/13, mutation={mutation}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir', type=Path, required=True)
    parser.add_argument('--mutation', choices=tuple(MUTATIONS))
    parser.add_argument('--depth', type=int, choices=(32, 48), default=48)
    args = parser.parse_args()
    generate(args.out_dir, args.mutation, args.depth)
