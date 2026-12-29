from dataclasses import replace
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from generate_seq_traces import generate
from seq_proto import Inputs, Sequencer, decode, pack_fields, INPUT_FIELDS, OUTPUT_FIELDS


class ModelChecks(unittest.TestCase):
    def test_sample_shift_accumulation_overflow_and_veto(self):
        for pin in range(4):
            for levels in range(16):
                for value in (0,0xFFFFFFFF,0x80000000,0x7FFFFFFF,0xA55A3CC3):
                    model=Sequencer()
                    model.cycle(Inputs(instruction=0xB000,receive_data=value))
                    request=Inputs(instruction=0xB110+pin,input_levels=levels,runtime_active=True)
                    for field in ('input_ready','execution_allowed','enable','active_valid'):
                        before,_=model.cycle(replace(request,**{field:False}))
                        self.assertFalse(before['retire'])
                        self.assertEqual((model.pc,model.accumulator),(1,value))
                    before,_=model.cycle(request)
                    self.assertTrue(before['retire'])
                    self.assertFalse(any(before[k] for k in ('pin','pop','push','launch','safe')))
                    self.assertEqual((model.pc,model.accumulator),(2,((value*2)+((levels>>pin)&1))%2**32))

    def test_sample_ready_selection_and_veto(self):
        for pin in range(4):
            for levels in range(16):
                model=Sequencer()
                model.cycle(Inputs(instruction=0xB000,receive_data=0xFFFFFFFF))
                request=Inputs(instruction=0xB108+pin,input_levels=levels,runtime_active=True)
                for field in ('input_ready','execution_allowed','enable','active_valid'):
                    before,_=model.cycle(replace(request,**{field:False}))
                    self.assertFalse(before['retire'])
                    self.assertEqual((model.pc,model.accumulator),(1,0xFFFFFFFF))
                before,_=model.cycle(request)
                self.assertTrue(before['retire'])
                self.assertFalse(any(before[k] for k in ('pin','pop','push','launch','safe')))
                self.assertEqual((model.pc,model.accumulator),(2,(levels>>pin)&1))
        for word in (0xB10C,0xB10F,0xB114):
            self.assertEqual(decode(word,32)[0],'TRAP')

    def test_open_drain_bit_mapping_and_grants(self):
        for pin in range(4):
            for bit in range(32):
                for value in (0, 1 << bit, 0xFFFFFFFF ^ (1 << bit)):
                    model=Sequencer()
                    model.cycle(Inputs(instruction=0xB000,receive_data=value))
                    request=Inputs(instruction=0x0800|(bit<<2)|pin,pin_accept=True)
                    for field in ('pin_accept','execution_allowed','enable','active_valid'):
                        before,_=model.cycle(replace(request,**{field:False}))
                        self.assertFalse(before['retire'])
                        self.assertEqual(model.pc,1)
                    before,_=model.cycle(request)
                    self.assertEqual((before['mask'],before['data'],before['oe']),
                                     (1<<pin,0,0 if (value>>bit)&1 else 1<<pin))
                    self.assertTrue(before['pin'] and before['retire'])
                    self.assertEqual(model.accumulator,value)

    def test_trace_file_hash_and_reproduction(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            generate(folder, 16, 0x1A2B)
            trace = (folder / "16_001a2b.mem").read_bytes()
            report = json.loads((folder / "16_001a2b.json").read_text(encoding="utf-8"))
            self.assertEqual(hashlib.sha256(trace).hexdigest(), report["trace_sha256"])
            self.assertNotIn(b"\r", trace)
            generate(folder, 16, 0x1A2B)
            self.assertEqual(trace, (folder / "16_001a2b.mem").read_bytes())

    def test_binary_encoding_counts(self):
        for depth in (16, 32):
            # Four exact words, three full immediate pages, SHL32, XFER64, JMP depth.
            self.assertEqual(sum(decode(word, depth)[0] != "TRAP" for word in range(65536)),
                             7 + 3 * 4096 + 64 + 160 + depth + 16 + 127*8 + 64*depth + 255 + depth + 128)
            self.assertEqual(decode(0x9000 + depth, depth)[0], "TRAP")

    def test_uart_frame_construction_for_every_byte(self):
        for value in range(256):
            model = Sequencer()
            model.cycle(Inputs(instruction=0x3000, pop_accept=True, pop_data=value))
            model.cycle(Inputs(instruction=0x6001))
            model.cycle(Inputs(instruction=0x5200))
            bits = [(model.accumulator >> i) & 1 for i in range(10)]
            self.assertEqual(bits, [0] + [(value >> i) & 1 for i in range(8)] + [1])

    def test_stalls_and_grants(self):
        for word, grant in ((0x1111, "pin_accept"), (0x2000, "safe_accept"),
                            (0x3000, "pop_accept"), (0x7001, "launch_accept")):
            model = Sequencer()
            inputs = Inputs(instruction=word)
            self.assertFalse(model.cycle(inputs)[0]["retire"])
            self.assertEqual(model.pc, 0)
            granted = replace(inputs, **{grant: True})
            for disabled in ("enable", "execution_allowed", "active_valid"):
                self.assertFalse(model.cycle(replace(granted, **{disabled: False}))[0]["retire"])
                self.assertEqual(model.pc, 0)
            self.assertTrue(model.cycle(granted)[0]["retire"])
            self.assertEqual(model.pc, 1)

    def test_bounds_fault_and_initialization(self):
        for depth in (16, 32):
            model = Sequencer(depth)
            model.cycle(Inputs(instruction=0x9000 + depth - 1))
            model.cycle(Inputs())
            self.assertEqual(model.pc, depth)
            before, after = model.cycle(Inputs(instruction=0x1111, pin_accept=True))
            self.assertEqual(before["address"], 0)
            self.assertFalse(before["pin"])
            self.assertTrue(after["fault"])
            self.assertFalse(model.cycle(Inputs())[0]["retire"])
            model.cycle(Inputs(initialize=True, active_valid=False, enable=False, execution_allowed=False))
            self.assertEqual((model.pc, model.accumulator, model.fault), (0, 0, False))

    def test_reset_and_alu_width(self):
        model = Sequencer()
        model.cycle(Inputs(instruction=0x4FFF))
        model.cycle(Inputs(instruction=0x601F))
        self.assertEqual(model.accumulator, 0x80000000)
        model.cycle(Inputs(instruction=0x6001))
        self.assertEqual(model.accumulator, 0)
        model.cycle(Inputs(instruction=0x4AAA))
        before, after = model.cycle(Inputs(reset_n=False, instruction=0x4001))
        self.assertEqual(before["accumulator"], 0)
        self.assertEqual(after["pc"], 0)
        self.assertFalse(after["retire"])

    def test_wait_and_raw_operand_fields(self):
        model = Sequencer()
        self.assertFalse(model.cycle(Inputs(instruction=0x8000, runtime_active=True))[0]["retire"])
        self.assertTrue(model.cycle(Inputs(instruction=0x8000))[0]["retire"])
        signals = model.observe(Inputs(instruction=0x1A53))
        self.assertEqual((signals["mask"], signals["data"], signals["oe"]), (10, 5, 3))

    def test_input_validation_and_trace_bounds(self):
        for kwargs in ({"instruction": 65536}, {"pop_data": -1}, {"enable": 1}):
            with self.assertRaises(ValueError):
                Inputs(**kwargs)
        self.assertEqual(sum(width for _, width in INPUT_FIELDS), 88)
        self.assertEqual(sum(width for _, width in OUTPUT_FIELDS), 72)
        with self.assertRaises(ValueError):
            pack_fields({"pc": 64}, [("pc", 6)])

    def test_qualification_full_intervals_and_interruption(self):
        model = Sequencer()
        inputs = Inputs(instruction=0xB414, period=3)  # pin 0 high, two periods
        for _ in range(6):
            self.assertFalse(model.cycle(inputs)[0]["retire"])
        self.assertFalse(model.cycle(replace(inputs, input_levels=0))[0]["retire"])
        for _ in range(6):
            self.assertFalse(model.cycle(inputs)[0]["retire"])
        self.assertFalse(model.cycle(replace(inputs, execution_allowed=False))[0]["retire"])
        self.assertTrue(model.cycle(inputs)[0]["retire"])
        model.cycle(replace(inputs, enable=False))
        self.assertEqual(model.qualify_periods, 0)
        for _ in range(10):
            self.assertFalse(model.cycle(replace(inputs, period=0))[0]["retire"])

    def test_second_qualification_waits_again(self):
        model = Sequencer()
        for instruction in (0xB40C, 0xB40D):  # pin 0 high, then pin 1 high, one period each
            inputs = Inputs(instruction=instruction, period=4, input_levels=3)
            for _ in range(4):
                self.assertFalse(model.cycle(inputs)[0]["retire"])
            self.assertTrue(model.cycle(inputs)[0]["retire"])

    def test_receive_extract_branch_and_blocked_delivery(self):
        for value in range(256):
            model = Sequencer()
            model.cycle(Inputs(instruction=0xB000, receive_data=0x8000 | (value<<7)))
            model.cycle(Inputs(instruction=0xD1A0))  # start bit 6 = 1 -> address 0
            self.assertEqual(model.pc, 2)
            model.cycle(Inputs(instruction=0xD3C0))  # stop bit 15 = 0 -> address 0
            self.assertEqual(model.pc, 3)
            model.cycle(Inputs(instruction=0xE007))
            self.assertEqual(model.accumulator & 255, value)
            before, _ = model.cycle(Inputs(instruction=0xC000))
            self.assertTrue(before["push"])
            self.assertFalse(before["retire"])
            self.assertEqual(model.pc, 4)
            self.assertTrue(model.cycle(Inputs(instruction=0xC000, push_accept=True))[0]["retire"])

    def test_nonblocking_push_and_overflow_lifetime(self):
        model = Sequencer()
        inputs = Inputs(instruction=0xC001)
        for field in ('enable', 'execution_allowed', 'active_valid'):
            before, after = model.cycle(replace(inputs, **{field: False}))
            self.assertFalse(before['retire'])
            self.assertFalse(before['push_drop'])
            self.assertFalse(after['push_overflow'])
        before, after = model.cycle(inputs)
        self.assertTrue(before['push'] and before['retire'] and before['push_drop'])
        self.assertTrue(after['push_overflow'])
        before, after = model.cycle(replace(inputs, push_accept=True))
        self.assertTrue(before['retire'])
        self.assertFalse(before['push_drop'])
        self.assertTrue(after['push_overflow'])
        model.cycle(Inputs(initialize=True, enable=False))
        self.assertFalse(model.push_overflow)
        model.cycle(inputs)
        model.cycle(Inputs(reset_n=False))
        self.assertFalse(model.push_overflow)

    def test_bounded_loop_counts_stalls_and_accumulator(self):
        for depth in (16,32):
            for count in range(1,256):
                model=Sequencer(depth)
                model.cycle(Inputs(instruction=0xF100 | count))
                model.cycle(Inputs(instruction=0x3000,pop_accept=True,pop_data=0xA5))
                for remaining in range(count,0,-1):
                    for field in ('enable','execution_allowed','active_valid'):
                        before,_=model.cycle(Inputs(instruction=0xF202,**{field:False}))
                        self.assertFalse(before['retire'])
                        self.assertEqual(model.loop_remaining,remaining)
                    model.cycle(Inputs(instruction=0xF202))
                    self.assertEqual(model.pc,2 if remaining>1 else 3)
                    self.assertEqual(model.accumulator,0xA5)
                model.cycle(Inputs(instruction=0xF200))
                self.assertEqual((model.pc,model.loop_remaining),(4,0))

    def test_loop_replacement_reset_and_illegal_target(self):
        for depth in (16,32):
            for reset in ('initialize','reset_n'):
                model=Sequencer(depth)
                model.cycle(Inputs(instruction=0xF1FF))
                model.cycle(Inputs(instruction=0xF102))
                self.assertEqual(model.loop_remaining,2)
                model.cycle(Inputs(enable=False,execution_allowed=False,
                    **{reset: reset=='initialize'}))
                model.cycle(Inputs(instruction=0xF200))
                self.assertEqual((model.pc,model.loop_remaining),(1,0))
            for word in (0xF100,0xF200+depth,0xF000,0xF220,0xFFFF):
                model=Sequencer(depth)
                model.cycle(Inputs(instruction=word))
                self.assertTrue(model.fault)


if __name__ == "__main__":
    unittest.main()
