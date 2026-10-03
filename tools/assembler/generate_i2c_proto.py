"""Real loader images for the write-address probe and an independent UART peer."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT=Path(__file__).resolve().parents[2]

def generate(folder,mutation=None):
    folder.mkdir(parents=True,exist_ok=True)
    text=(ROOT/'programs/i2c_probe_proto.asm').read_text(encoding='utf-8')
    replacements={
        'drive_high':('\nbit: ODBIT 0, 7\n','\nbit: PIN 1, 1, 1\n'),
        'early_safe':('\nSHL 1\n','\nSAFE\n'),
        'ignore_nack':('\nREADRX\n','\nMOVI 0\n'),
        'ignore_stretch':('\nPIN 2, 0, 0\nQUALIFY 1, 1, 1\nPIN 2, 0, 2\n',
                           '\nPIN 2, 0, 0\nNOP\nPIN 2, 0, 2\n')}
    if mutation:
        old,new=replacements[mutation]
        assert old in text
        text=text.replace(old,new)
    uart=(ROOT/'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    images=[]
    for source,ch,bank,tag,period,count,width,lsb in (
        (text,0,1,0x401,8,1,8,False),(uart,1,1,0x402,11,10,16,True),
        (text,0,0,0x403,13,1,8,False)):
        _,packed,used=make_image(source,32,ch,bank,tag,period,count,width,lsb)
        assert used==(31 if ch==0 else 12)
        images.append(packed)
    (folder/'32.mem').write_bytes(''.join(f'{word:04x}\n' for image in images
        for word in dev_image.vector_words(image)).encode('ascii'))
    (folder/'32.json').write_text(json.dumps(images,indent=2)+'\n',encoding='utf-8')
    print(f'Generated I2C probe/UART images: depth=32, H=8/13, mutation={mutation}')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir',type=Path,required=True)
    parser.add_argument('--mutation',choices=('drive_high','early_safe','ignore_nack','ignore_stretch'))
    args=parser.parse_args()
    generate(args.out_dir,args.mutation)
