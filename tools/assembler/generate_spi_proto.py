"""Generate real loader images for the SPI mode-0 / peer UART wire test."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT = Path(__file__).resolve().parents[2]


def generate(folder, burst_bytes=1, mutation=None, loop=False):
    folder.mkdir(parents=True, exist_ok=True)
    name = ('spi_master_mode0_loop4_proto.asm' if loop else
            'spi_master_mode0_proto.asm' if burst_bytes==1 else f'spi_master_mode0_burst{burst_bytes}_proto.asm')
    spi = (ROOT / 'programs' / name).read_text(encoding='utf-8')
    if loop:
        spi = spi.replace('next: SETLOOP 4', f'next: SETLOOP {burst_bytes}')
    if mutation == 'early_cs':
        spi = spi.replace('\nREADRX\n', '\nPIN 8, 8, 8\n', 1)
    elif mutation == 'early_safe':
        spi = spi.replace('\nPUSH\n', '\nSAFE\n', 1)
    elif mutation == 'single_byte':
        spi = (ROOT / 'programs/spi_master_mode0_proto.asm').read_text(encoding='utf-8')
    uart = (ROOT / 'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    for depth in (16,32):
        if not loop and burst_bytes==4 and depth==16:
            continue  # Deliberate program-fit failure is covered by assembler tests.
        images = []
        for text,ch,bank,tag,period,count,width,lsb in (
                (spi,0,1,0x301,4,16,8,False), (uart,1,1,0x302,11,10,16,True),
                (spi,0,0,0x303,7,16,8,False)):
            _,packed,used = make_image(text,depth,ch,bank,tag,period,count,width,lsb)
            images.append(packed)
            assert used == ((11 if mutation=='single_byte' else 13 if loop else 6+5*burst_bytes) if ch==0 else 12)
        (folder / f'{depth}.mem').write_bytes(''.join(f'{word:04x}\n' for packed in images
            for word in dev_image.vector_words(packed)).encode('ascii'))
        (folder / f'{depth}.json').write_text(json.dumps(images,indent=2)+'\n',encoding='utf-8')
        print(f'Generated SPI/UART images: depth={depth}, SPI H=4/7, burst={burst_bytes}, loop={loop}, mutation={mutation}')


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir',type=Path,required=True)
    parser.add_argument('--burst-bytes',type=int,default=1)
    parser.add_argument('--loop',action='store_true')
    parser.add_argument('--mutation',choices=('early_cs','early_safe','single_byte'))
    args=parser.parse_args()
    if not 1<=args.burst_bytes<=255 or (not args.loop and args.burst_bytes not in (1,2,4)):
        parser.error('burst must be 1..255 with --loop, or 1/2/4 without it')
    if args.mutation and args.burst_bytes==1:
        parser.error('program mutations require a burst program')
    generate(args.out_dir,args.burst_bytes,args.mutation,args.loop)
