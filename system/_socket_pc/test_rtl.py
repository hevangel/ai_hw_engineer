"""Run after ./build_rtl.sh. No QEMU or firmware downloads needed."""
import tempfile
from itertools import product
from pathlib import Path
import unittest

import rtl_backend as rtl
from server import PC

SIGNATURES = {'dx': '0400', 'sx': '0420', 'amd': '0411', 'cyrix': '041A', 'p5': '0517'}


class RTLBoot(unittest.TestCase):
    def test_boards(self):
        for family, models in rtl.MODELS.items():
            with tempfile.TemporaryDirectory() as tmp:
                pc = PC(family, Path(tmp))
                pc.set_engine('rtl')
                self.assertEqual(pc.choices['CPU'], list(models))
                self.assertEqual(pc.board['socket'], 3 if family == '486' else 4)
                for invalid in (dict(pc.selected, CPU='Intel Pentium MMX'),
                                dict(pc.selected, Sound='Ensoniq AudioPCI')):
                    with self.assertRaises(ValueError):
                        pc.start(invalid)
                for cpu, sound, parallel in product(models, *rtl.SLOTS.values()):
                    with self.subTest(cpu=cpu, sound=sound, parallel=parallel):
                        parts = {'CPU': cpu, 'Sound': sound, 'Parallel I/O': parallel}
                        try:
                            pc.start(parts)
                            with self.assertRaises(ValueError):
                                pc.set_engine('qemu')
                            with self.assertRaises(ValueError):
                                pc.start(parts)
                            frame = rtl.advance(pc, 256, capture=True)
                            self.assertIn('0x' + SIGNATURES[models[cpu]], frame['text'])
                            self.assertIn('RAM + ALU    PASS', frame['text'])
                            self.assertEqual('8255 loopback PASS' in frame['text'], parallel != 'Empty')
                            self.assertEqual('AdLib OPL2' in frame['text'], sound != 'Empty')
                            self.assertNotIn('Keyboard test > x', frame['text'])
                            self.assertGreater(frame['writes'], 100)
                            trace = (pc.directory / 'bus.vcd').read_text()
                            self.assertEqual(trace.count('\n1c\n'), 256)
                            self.assertIn('b0000000001100100 p', trace)
                            rtl.type_key(pc, 'x')
                            echoed = rtl.advance(pc, 128)
                            self.assertIn('Keyboard test > x', echoed['text'])
                            self.assertGreater(echoed['retired'], frame['retired'])
                        finally:
                            pc.stop()
                pc.set_engine('qemu')
                self.assertIn('Display', pc.choices)
