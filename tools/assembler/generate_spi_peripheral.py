"""Loader images for the unchanged-ISA SPI peripheral feasibility experiment."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]


def generate(out, mutation=None):
    out.mkdir(parents=True, exist_ok=True)
    spi = (ROOT/'programs/spi_peripheral_id_proto.asm').read_text()
    uart = (ROOT/'programs/uart_tx_8n1_proto.asm').read_text()
    if mutation == 'wrong_reply':
        spi = spi.replace('MOVI 0xa5', 'MOVI 0xa4')
    elif mutation == 'ignore_abort':
        spi = spi.replace('JBIT 1, 1, abort', 'NOP')
    elif mutation == 'drive_deselected':
        spi = spi.replace('PIN 4, 0, 0', 'PIN 4, 0, 4')
    images = []
    for program,ch,bank,tag,period in (
        (spi,0,1,0x801,8), (uart,1,1,0x802,11),
        (spi.replace('MOVI 0xa5','MOVI 0x5a'),0,0,0x803,8)):
        _,packed,used = make_image(program,32,ch,bank,tag,period)
        assert used == (31 if ch==0 else 12)
        images.append(packed)
    (out/'images.mem').write_text(''.join(f'{word:04x}\n' for img in images
        for word in dev_image.vector_words(img)),encoding='ascii')
    (out/'images.json').write_text(json.dumps(images,indent=2)+'\n')
    print('SPI peripheral fits 31/32 words; UART peer fits 12/32; mutation:',mutation)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--mutation',choices=('wrong_reply','ignore_abort','drive_deselected'))
    args = parser.parse_args()
    generate(args.out,args.mutation)
