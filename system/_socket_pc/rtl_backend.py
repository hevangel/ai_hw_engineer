"""Verilated PC board. A frame advances a bounded number of simulated clocks."""
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent
MODELS = {
    '486': {'Intel 486DX': 'dx', 'Intel 486SX': 'sx',
            'AMD Am486DX': 'amd', 'Cyrix Cx486DX': 'cyrix'},
    'pentium': {'Intel Pentium P5': 'p5'},
}
SLOTS = {'Sound': ['AdLib', 'Empty'], 'Parallel I/O': ['8255 loopback', 'Empty']}


def executable(model):
    return ROOT / 'work' / model / 'simulator'


def processors(family):
    return [name for name, model in MODELS[family].items() if executable(model).is_file()]


def assemble(directory):
    obj = directory / 'monitor.o'
    rom = directory / 'monitor.bin'
    subprocess.run(['as', '--32', ROOT / 'rtl/monitor.S', '-o', obj], check=True)
    subprocess.run(['ld', '-m', 'elf_i386', '-Ttext', '0', '--oformat', 'binary',
                    obj, '-o', rom], check=True)
    return rom


def start(pc, selected):
    cpu = MODELS[pc.family][selected['CPU']]
    rom = assemble(pc.directory)
    return subprocess.Popen([
        executable(cpu), rom, str(pc.board['ram']),
        str(int(selected['Parallel I/O'] != 'Empty')),
        str(int(selected['Sound'] != 'Empty')),
    ], cwd=pc.directory, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def advance(pc, cycles, key=0, capture=False):
    if not pc.process or pc.engine != 'rtl':
        raise ValueError('Power on the RTL machine first')
    pc.process.stdin.write(f'{key} {cycles} {int(capture)}\n')
    pc.process.stdin.flush()
    fields = pc.process.stdout.readline().rstrip('\n').split(' ', 8)
    if len(fields) != 9 or len(fields[-1]) != 2000:
        raise RuntimeError('RTL simulator exited or returned an invalid frame')
    clocks, retired, reads, writes, addr, halt, fault, pending = map(int, fields[:-1])
    if fault or halt:
        raise RuntimeError(f'RTL stopped near memory read 0x{addr:08X}')
    if pending:
        raise RuntimeError('Guest did not read the keyboard')
    return dict(clocks=clocks, retired=retired, reads=reads, writes=writes,
                text='\n'.join(fields[-1][i:i+80] for i in range(0, 2000, 80)))


def type_key(pc, key):
    if key in ('ret', 'space'):
        code = 13 if key == 'ret' else 32
    elif len(key) == 1 and key.isascii() and key.isalnum():
        code = ord(key)
    else:
        raise ValueError('The RTL monitor accepts letters, digits, space and Enter')
    advance(pc, 2048, key=code)
