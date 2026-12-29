import argparse
import json
from pathlib import Path
import unittest
import proto_asm as asm

ROOT = Path(__file__).resolve().parents[2]


class AssemblerChecks(unittest.TestCase):
    def test_i2c_multiread_program_fit(self):
        source=(ROOT/'programs/i2c_read_proto.asm').read_text()
        words,used=asm.assemble(source,48)
        self.assertEqual(used,34)
        self.assertEqual(words[19:25],[0xD4D9,0xC000,0xD03C,0x3000,0x51FE,0x9009])
        self.assertEqual(words[25:28],[0xE001,0xC000,0xD216])
        self.assertEqual(words[33:35],[0x9000,0xF000])
        with self.assertRaisesRegex(ValueError,'does not fit'):asm.assemble(source,32)

    def test_i2c_read_fit_and_sample_shift(self):
        source=(ROOT/'programs/i2c_read1_proto.asm').read_text()
        words,used=asm.assemble(source,48)
        self.assertEqual(used,32)
        self.assertEqual(words[6],0x5401)
        self.assertEqual(words[16],0xB110)
        self.assertEqual(words[19],0xD4D8)
        self.assertEqual(words[21:26],[0xD03A,0x41FF,0x9009,0xE001,0xC000])
        self.assertEqual(words[31:],[0x9000]+[0xF000]*16)
        with self.assertRaisesRegex(ValueError,'does not fit'):asm.assemble(source,16)
        self.assertEqual(asm.assemble('SAMPLESHIFT 0\nSAMPLESHIFT 3',16)[0][:2],[0xB110,0xB113])
        for source in ('SAMPLESHIFT -1','SAMPLESHIFT 4','SAMPLESHIFT','SAMPLESHIFT 0,1'):
            with self.assertRaises(ValueError):asm.assemble(source,16)

    def test_i2c_write_fit_and_sample(self):
        source=(ROOT/'programs/i2c_write_proto.asm').read_text()
        words,used=asm.assemble(source,48)
        self.assertEqual(used,32)
        self.assertEqual(words[10:15],[0x1202,0xB409,0x0820,0xB419,0x1200])    # hold SDA one period after SCL falls
        self.assertEqual(words[18],0xB108)
        self.assertEqual(words[21:26],[0xD03A,0x3000,0xD01A,0x3000,0x9007])
        self.assertEqual(words[31:],[0x9000]+[0xF000]*16)
        with self.assertRaisesRegex(ValueError,'does not fit'):asm.assemble(source,16)
        self.assertEqual(asm.assemble('SAMPLE 0\nSAMPLE 3',16)[0][:2],[0xB108,0xB10B])
        for source in ('SAMPLE -1','SAMPLE 4','SAMPLE','SAMPLE 0,1'):
            with self.assertRaises(ValueError):asm.assemble(source,16)

    def test_i2c_probe_and_open_drain_operands(self):
        source=(ROOT/'programs/i2c_probe_proto.asm').read_text()
        words,used=asm.assemble(source,48)
        self.assertEqual(used,32)
        self.assertEqual(words[10],0x081C)
        self.assertEqual(words[15],0xF208)
        self.assertEqual(words[31:33],[0x9001,0xF000])
        with self.assertRaisesRegex(ValueError,'does not fit'):asm.assemble(source,16)
        self.assertEqual(asm.assemble('ODBIT 0,0\nODBIT 3,31',16)[0][:2],[0x0800,0x087F])
        for source in ('ODBIT 4,0','ODBIT 0,32','ODBIT 0,-1','ODBIT 0','ODBIT 0,0,0'):
            with self.assertRaises(ValueError):asm.assemble(source,16)

    def test_i2c_delays_come_from_the_timer(self):
        # The controllers run at any clock. The target is for 60 MHz only, and uses NOPs to outlast a spike.
        for path in (ROOT/'programs').glob('i2c_*_proto.asm'):
            code=[line.split(';')[0] for line in path.read_text().splitlines()]
            self.assertFalse([line for line in code if 'NOP' in line],path.name)

    def test_loop_program_fit_and_operands(self):
        source=(ROOT/'programs/spi_master_mode0_loop4_proto.asm').read_text()
        for depth in (16,32):
            words,used=asm.assemble(source,depth)
            self.assertEqual(used,13)
            self.assertEqual(words[2],0xF104)
            self.assertEqual(words[9],0xF203)
            self.assertEqual(words[10:13],[0x1888,0x2000,0x9002])
            self.assertEqual(asm.assemble(f'SETLOOP 255\nLOOP {depth-1}',depth)[0][:2],
                             [0xF1FF,0xF200+depth-1])
        for source in ('SETLOOP 0','SETLOOP 256','SETLOOP -1','SETLOOP','LOOP 16','LOOP missing','LOOP 0 1'):
            with self.assertRaises(ValueError): asm.assemble(source,16)

    def test_burst_program_fit_and_boundaries(self):
        for count in (2,4):
            source=(ROOT / f'programs/spi_master_mode0_burst{count}_proto.asm').read_text()
            words,used=asm.assemble(source,32)
            self.assertEqual(used,6+5*count)
            self.assertEqual(words[:4],[0x1f8b,0x2000,0x3000,0x1808])
            self.assertEqual(words[:used].count(0x7050),count)
            self.assertEqual(words[:used].count(0xc000),count)
            self.assertEqual(words[:used].count(0x2000),2)
            self.assertEqual(words[5*count+1],0x1888)
            self.assertEqual(words[used-2:used],[0x2000,0x9002])
            if count==2:
                self.assertEqual(asm.assemble(source,16)[1],16)
            else:
                with self.assertRaisesRegex(ValueError,'does not fit'):
                    asm.assemble(source,16)

    def test_spi_program_and_pair_count(self):
        words, used = asm.assemble((ROOT / 'programs/spi_master_mode0_proto.asm').read_text(),16)
        self.assertEqual(used,11)
        self.assertEqual(words[:used],[0x1f8b,0x2000,0x3000,0x1808,0x7050,0x8000,
                                      0x1888,0xb000,0xc000,0x2000,0x9002])
        self.assertEqual(asm.assemble('PXFER 0\nPXFER 62',16)[0][:2],[0x7040,0x707e])
        for text in ('PXFER 1','PXFER 63','PXFER 64'):
            with self.assertRaises(ValueError):
                asm.assemble(text,16)

    def test_rx_program_and_operand_boundaries(self):
        words, used = asm.assemble((ROOT / 'programs/uart_rx_8n1_proto.asm').read_text(), 16)
        self.assertEqual(used, 12)
        self.assertEqual(words[:used], [0x1100,0xB454,0x2000,0xB100,0xA00A,0x8000,
                                       0xB000,0xD1A1,0xD3C1,0xE007,0xC000,0x9001])
        for text in ('QUALIFY 0 1 0','QUALIFY 0 1 128','WAITPIN 4 0','WAITPIN 0 2',
                     'JBIT 32 0 0','JBIT 0 2 0','JBIT 0 0 16','RXFER 64','SHR 32','PUSH 1'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                asm.assemble(text,16)

    def test_streaming_rx_program(self):
        words, used = asm.assemble((ROOT / 'programs/uart_rx_stream_8n1_proto.asm').read_text(),16)
        paced, _ = asm.assemble((ROOT / 'programs/uart_rx_8n1_proto.asm').read_text(),16)
        self.assertEqual(used,12)
        self.assertEqual(words[:10],paced[:10])
        self.assertEqual(words[10:12],[0xC001,0x9002])
        with self.assertRaises(ValueError):
            asm.assemble('TRYPUSH 1',16)

    def test_uart_programs_fit_and_encode(self):
        for stops in (1, 2):
            text = (ROOT / f"programs/uart_tx_8n{stops}_proto.asm").read_text()
            words, used = asm.assemble(text, 16)
            self.assertEqual(used, 12)
            self.assertEqual(words[:4], [0x1111, 0x2000, 0x3000, 0x6001])
            self.assertEqual(words[4], 0x5200 if stops == 1 else 0x5600)
            self.assertEqual(words[11:], [0x9002] + [0xF000]*4)
            self.assertEqual(asm.assemble(text, 32)[0][:16], words)

    def test_bad_programs_reject(self):
        for text in ("", "POP 1", "SHL 32", "MOVI 4096", "PIN 1 1 16", "JMP 16",
                     "JMP missing", "a: NOP\na: NOP", "BAD", "NOP\n"*17):
            with self.subTest(text=text), self.assertRaises(ValueError):
                asm.assemble(text, 16)

    def test_operands_and_labels(self):
        words, used = asm.assemble("begin: MOVI 0xfff\nORI 0\nSHL 31\nXFER 63\nJMP begin", 16)
        self.assertEqual(words[:used], [0x4FFF, 0x5000, 0x601F, 0x703F, 0x9000])


def generate(folder, unsafe_stop=False):
    folder.mkdir(parents=True, exist_ok=True)
    for depth in (16, 32):
        images = []
        for channel, bank, tag, period, stops in ((0,1,0x101,8,1),(1,1,0x102,11,1),
                                                (0,0,0x103,13,2),(1,0,0x104,9,1)):
            text = (ROOT / f"programs/uart_tx_8n{stops}_proto.asm").read_text()
            if unsafe_stop:
                text = text.replace("XFER 1", "NOP ; removed stop hold")
            source, packed, used = asm.make_image(
                text,
                depth,channel,bank,tag,period,9+stops)
            images.append(packed)
        (folder / f"{depth}.mem").write_text("".join(f"{word:04x}\n" for image in images
            for word in asm.dev_image.vector_words(image)), encoding="ascii")
        (folder / f"{depth}.json").write_text(json.dumps(images,indent=2)+"\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--generate", type=Path, required=True)
    parser.add_argument("--unsafe-stop", action="store_true")
    args = parser.parse_args()
    generate(args.generate, args.unsafe_stop)
