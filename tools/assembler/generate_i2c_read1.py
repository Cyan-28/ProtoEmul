"""CRC-valid single-byte I2C read and peer UART images."""
import argparse
import json
from pathlib import Path
from proto_asm import make_image, dev_image

ROOT=Path(__file__).resolve().parents[2]
MUTATIONS={
    'drive_high':('ODBIT 0, 8','PIN 1, 1, 1'),
    'ignore_nack':('JBIT 0, 1, stop','NOP'),
    'ack_final_byte':('MOVI 0x1ff','MOVI 0x1fe'),
    'early_safe':('SAMPLESHIFT 0','SAFE'),
    'wrong_shift':('read_done: SHR 1','read_done: SHR 2'),
    'ignore_stretch':('PIN 2, 0, 0\nQUALIFY 1, 1, 1\nSAMPLESHIFT 0',
                      'PIN 2, 0, 0\nNOP\nSAMPLESHIFT 0')}

def generate(folder,mutation=None):
    folder.mkdir(parents=True,exist_ok=True)
    source=(ROOT/'programs/i2c_read1_proto.asm').read_text(encoding='utf-8')
    if mutation:
        old,new=MUTATIONS[mutation]
        assert source.count(old)==1
        source=source.replace(old,new)
    uart=(ROOT/'programs/uart_tx_8n1_proto.asm').read_text(encoding='utf-8')
    images=[]
    for text,ch,bank,tag,period,count,width,lsb in (
        (source,0,1,0x421,8,1,8,False),(uart,1,1,0x422,11,10,16,True),
        (source,0,0,0x423,13,1,8,False)):
        _,packed,used=make_image(text,48,ch,bank,tag,period,count,width,lsb)
        assert used==(37 if ch==0 else 12)
        images.append(packed)
    (folder/'48.mem').write_bytes(''.join(f'{word:04x}\n' for image in images
        for word in dev_image.vector_words(image)).encode('ascii'))
    (folder/'48.json').write_text(json.dumps(images,indent=2)+'\n',encoding='utf-8')
    print(f'Generated I2C read/UART images: depth=48, H=8/13, mutation={mutation}')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out-dir',type=Path,required=True)
    parser.add_argument('--mutation',choices=tuple(MUTATIONS))
    args=parser.parse_args()
    generate(args.out_dir,args.mutation)
