"""Loaded UART RX/TX images for the developer wire test."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]


def generate(folder, stream=False):
    folder.mkdir(parents=True, exist_ok=True)
    program = 'uart_rx_stream_8n1_proto.asm' if stream else 'uart_rx_8n1_proto.asm'
    rx = (ROOT / 'programs' / program).read_text(encoding='utf-8')
    tx = (ROOT / 'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    for depth in (16, 32):
        images = []
        for text, channel, bank, tag, period, delay in (
                (rx, 0, 1, 0x201, 32, 16), (tx, 1, 1, 0x202, 11, 11),
                (rx, 0, 0, 0x203, 37, 18)):
            _, packed, used = make_image(text, depth, channel, bank, tag, period, first_delay=delay)
            assert used == 12
            images.append(packed)
        (folder / f'{depth}.mem').write_bytes(''.join(f'{word:04x}\n' for packed in images
            for word in dev_image.vector_words(packed)).encode('ascii'))
        (folder / f'{depth}.json').write_text(json.dumps(images, indent=2)+'\n', encoding='utf-8')
        print(f'Generated RX/TX images, stream={stream}, depth={depth}, RX periods=32/37, 12 words each')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir', type=Path, required=True)
    parser.add_argument('--stream', action='store_true')
    args = parser.parse_args()
    generate(args.out_dir, args.stream)
