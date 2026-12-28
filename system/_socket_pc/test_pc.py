"""Run with python3 -m unittest in this directory, with QEMU on PATH."""
from itertools import product
import tempfile
import time
import unittest
from pathlib import Path
from server import PC, CPUS, CARDS, BOARDS


class BootTest(unittest.TestCase):
    def screen(self, pc, expected):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            pc.command('pmemsave', val=0xb8000, size=4000, filename='text.bin')
            text = (pc.directory / 'text.bin').read_bytes()[::2].decode('cp437')
            if expected in text:
                return text
            time.sleep(.1)
        self.fail(text.strip())

    def test_boards(self):
        for family in BOARDS:
            with tempfile.TemporaryDirectory() as tmp:
                pc = PC(family, Path(tmp))
                with self.assertRaises(ValueError):
                    pc.start(dict(pc.selected, CPU='Intel Pentium MMX' if family == '486' else 'Intel DX4'))
                if family == '486':
                    with self.assertRaises(ValueError):
                        pc.start(dict(pc.selected, Network='AMD PCnet'))
                for i, cpu in enumerate(pc.choices['CPU']):
                    with self.subTest(cpu=cpu):
                        config = {k: v[i % len(v)] for k, v in pc.choices.items()}
                        self.assertEqual(config['CPU'], cpu)
                        try:
                            pc.start(config)
                            with self.assertRaises(ValueError):
                                pc.start(config)
                            text = self.screen(pc, 'Keyboard test')
                            profile = CPUS[cpu][1]
                            self.assertIn('Family       ' + ('4' if family == '486' else '5'), text)
                            self.assertIn('Model        0x%X' % int(profile.split('model=')[1].split(',')[0]), text)
                            self.assertIn('x87 FPU      ' + ('absent' if '-fpu' in profile else 'present'), text)
                            self.assertIn('MMX          ' + ('present' if '+mmx' in profile else 'absent'), text)
                            self.assertIn(profile.split('vendor=')[1][:12] if 'vendor=' in profile else 'GenuineIntel', text)
                            self.assertTrue(pc.frame().startswith(b'\x89PNG'))
                            tree = pc.command('human-monitor-command', **{'command-line': 'info qtree'})
                            for slot in CARDS:
                                if config[slot] != 'Empty':
                                    device = CARDS[slot][config[slot]][1].split(',')[0]
                                    self.assertIn('dev: ' + device + ',', tree)
                            pc.command('send-key', keys=[dict(type='qcode', data='x')])
                            self.screen(pc, '> x')
                        finally:
                            pc.stop()
                        self.assertFalse(pc.state()['on'])

    def test_card_combinations(self):
        for family in BOARDS:
            with tempfile.TemporaryDirectory() as tmp:
                pc = PC(family, Path(tmp))
                for cards in product(*(pc.choices[slot] for slot in CARDS)):
                    with self.subTest(family=family, cards=cards):
                        try:
                            pc.start(dict(pc.selected, **dict(zip(CARDS, cards))))
                            self.screen(pc, 'Keyboard test')
                        finally:
                            pc.stop()
