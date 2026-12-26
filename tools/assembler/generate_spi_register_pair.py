"""Images for a two-register SPI device, unchanged ISA and open-drain MISO."""
import argparse
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]


def generate(out, mutation=None):
    out.mkdir(parents=True, exist_ok=True)
    source = (ROOT/'programs/spi_register_pair_proto.asm').read_text()
    if mutation == 'wrong_register':
        source = source.replace('JBIT 0, 1, status', 'JBIT 0, 0, status')
    elif mutation == 'ignore_abort':
        source = source.replace('JBIT 1, 1, release', 'NOP')
    elif mutation == 'drive_high':
        source = source.replace('ODBIT 2, 7', 'PIN 4, 4, 4')
    uart = (ROOT/'programs/uart_tx_8n1_proto.asm').read_text()
    images = []
    for program,ch,bank,tag,period in (
        (source,0,1,0xa01,8), (uart,1,1,0xa02,11),
        (source.replace('MOVI 0x5a','MOVI 0xe1'),0,0,0xa03,8)):
        _,packed,used = make_image(program,32,ch,bank,tag,period)
        assert used == (31 if ch==0 else 12)
        images.append(packed)
    (out/'images.mem').write_text(''.join(f'{word:04x}\n' for img in images
        for word in dev_image.vector_words(img)),encoding='ascii')
    print('SPI register pair fits 31/32 words; mutation:',mutation)


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--mutation',choices=('wrong_register','ignore_abort','drive_high'))
    args=parser.parse_args()
    generate(args.out,args.mutation)
