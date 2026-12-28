"""Local, single-machine front panel for two generations of x86 PC."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
from threading import Lock

import rtl_backend as rtl

ROOT = Path(__file__).resolve().parent
# Socket profiles describe guest-visible CPU features, not electrical adapters.
BOARDS = {
    '486': dict(socket=3, buses=['ISA'], machine='isapc', ram=16),
    'pentium': dict(socket=7, buses=['ISA', 'PCI'], machine='pc', ram=32),
}
CPUS = {
    'Intel 486DX': (3, '486,model=1'),
    'Intel 486SX': (3, '486,model=2,-fpu'),
    'Intel 486DX2': (3, '486,model=3'),
    'Intel DX4': (3, '486,model=8'),
    'AMD Am486DX2': (3, '486,vendor=AuthenticAMD,model=3'),
    'AMD Am486DX4': (3, '486,vendor=AuthenticAMD,model=8'),
    'AMD Am5x86': (3, '486,vendor=AuthenticAMD,model=14'),
    'Intel Pentium P54C': (7, 'pentium,model=2,-mmx'),
    'Intel Pentium MMX': (7, 'pentium,model=4,+mmx'),
    'AMD K5': (7, 'pentium,vendor=AuthenticAMD,model=1,-mmx'),
    'AMD K6': (7, 'pentium,vendor=AuthenticAMD,model=6,+mmx'),
    'Cyrix 6x86': (7, 'pentium,vendor=CyrixInstead,model=2,-mmx'),
    'IDT WinChip C6': (7, 'pentium,vendor=CentaurHauls,model=4,+mmx'),
}
CARDS = {
    'Display': {
        'Standard VGA': ('ISA', 'isa-vga'),
        'Cirrus Logic GD54xx': ('ISA', 'isa-cirrus-vga'),
        'Cirrus Logic PCI': ('PCI', 'cirrus-vga'),
        'VGA PCI': ('PCI', 'VGA'),
    },
    'Sound': {
        'Sound Blaster 16': ('ISA', 'sb16,audiodev=mute'),
        'AdLib': ('ISA', 'adlib,audiodev=mute'),
        'Ensoniq AudioPCI': ('PCI', 'ES1370,audiodev=mute'),
    },
    'Network': {
        'NE2000': ('ISA', 'ne2k_isa'),
        'NE2000 PCI': ('PCI', 'ne2k_pci'),
        'AMD PCnet': ('PCI', 'pcnet'),
    },
}


def options(board):
    choices = {'CPU': [name for name, (socket, _) in CPUS.items()
                       if socket == board['socket']]}
    for slot, cards in CARDS.items():
        choices[slot] = [] if slot == 'Display' else ['Empty']
        choices[slot].extend(name for name, (bus, _) in cards.items()
                             if bus in board['buses'])
    return choices


def prepare_disk(directory, floppy):
    disk = directory / 'boot.img'
    if floppy:
        shutil.copyfile(floppy, disk)
    else:
        obj = directory / 'probe.o'
        subprocess.run(['as', '--32', ROOT / 'probe.S', '-o', obj], check=True)
        subprocess.run(['ld', '-m', 'elf_i386', '-Ttext', '0x7c00', '--oformat',
                        'binary', obj, '-o', disk], check=True)
        with disk.open('ab') as out:
            out.truncate(1474560)
    return disk


class PC:
    def __init__(self, family, directory, floppy=None):
        self.family = family
        self.directory = directory
        self.floppy = floppy
        self.process = None
        self.set_engine('qemu')

    def set_engine(self, engine):
        if self.process:
            raise ValueError('Power off before changing execution engines')
        if engine == 'rtl':
            cpus = rtl.processors(self.family)
            if not cpus:
                raise ValueError('Start run_system.sh with --rtl to build the RTL cores')
            self.board = dict(socket=3 if self.family == '486' else 4, buses=['ISA'],
                              ram=BOARDS[self.family]['ram'])
            self.choices = {'CPU': cpus, **rtl.SLOTS}
            self.media = 'RTL monitor ROM'
        elif engine == 'qemu':
            self.board = BOARDS[self.family]
            self.choices = options(self.board)
            self.media = self.floppy.name if self.floppy else 'CPUID diagnostic'
        else:
            raise ValueError('Unknown execution engine')
        self.engine = engine
        self.selected = {k: v[0] for k, v in self.choices.items()}

    def state(self):
        if self.process and self.process.poll() is not None:
            self.stop()
        return dict(family=self.family, engine=self.engine, **self.board, media=self.media,
                    choices=self.choices, selected=self.selected, on=bool(self.process),
                    card_bus={name: 'ISA' for v in rtl.SLOTS.values() for name in v if name != 'Empty'}
                    if self.engine == 'rtl' else {name: bus for cards in CARDS.values()
                           for name, (bus, _) in cards.items()})

    def receive(self):
        while True:
            line = self.process.stdout.readline()
            if not line:
                self.stop()
                raise RuntimeError('Guest exited. Check QEMU output in the terminal.')
            data = json.loads(line)
            if 'error' in data:
                raise RuntimeError(data['error']['desc'])
            if 'event' not in data:
                return data

    def command(self, name, **args):
        if not self.process:
            raise ValueError('Power is off')
        request = json.dumps(dict(execute=name, arguments=args))
        self.process.stdin.write(request + '\n')
        self.process.stdin.flush()
        return self.receive()['return']

    def start(self, selected):
        if self.process:
            raise ValueError('Power off before changing hardware')
        if (not isinstance(selected, dict) or selected.keys() != self.choices.keys()
                or any(selected[k] not in v for k, v in self.choices.items())):
            raise ValueError('Incompatible processor or card selection')
        if self.engine == 'rtl':
            self.process = rtl.start(self, selected)
            try:
                frame = rtl.advance(self, 50000)
                if 'Keyboard test >' not in frame['text']:
                    raise RuntimeError('RTL diagnostic failed to reach the keyboard test')
            except Exception:
                self.stop()
                raise
            self.selected = selected.copy()
            return
        prepare_disk(self.directory, self.floppy)
        args = ['qemu-system-i386', '-accel', 'tcg', '-machine', self.board['machine'],
                '-cpu', CPUS[selected['CPU']][1], '-m', str(self.board['ram']),
                '-nodefaults', '-display', 'none', '-qmp', 'stdio', '-nic', 'none',
                '-audiodev', 'none,id=mute', '-boot', 'a',
                '-drive', 'file=boot.img,if=floppy,format=raw,readonly=on']
        for slot, cards in CARDS.items():
            if selected[slot] != 'Empty':
                args.extend(['-device', cards[selected[slot]][1]])
        self.process = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        text=True, cwd=self.directory)
        try:
            self.receive()
            self.command('qmp_capabilities')
        except Exception:
            self.stop()
            raise
        self.selected = selected.copy()

    def stop(self):
        if self.process:
            with self.process as proc:
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
            self.process = None

    def frame(self):
        self.command('screendump', filename='screen.png', format='png')
        return (self.directory / 'screen.png').read_bytes()


class Panel(BaseHTTPRequestHandler):
    def reply(self, body, mime='application/json', status=200):
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(body)

    # Serialize complete QMP transactions across clients, leaving idle
    # browser connections free to wait for their first HTTP request.
    lock = Lock()

    def do_GET(self):
        with self.lock:
            self.get_panel()

    def get_panel(self):
        pc = self.server.pc
        if self.path == '/':
            self.reply((ROOT / 'index.html').read_bytes(), 'text/html')
        elif self.path == '/tutorial.html':
            path = ROOT.parent / ('generic_' + pc.family) / 'host/tutorial.html'
            self.reply(path.read_bytes(), 'text/html')
        elif self.path == '/state':
            self.reply(json.dumps(pc.state()).encode())
        elif self.path == '/frame':
            try:
                if pc.engine == 'rtl':
                    self.reply(json.dumps(rtl.advance(pc, 2048)).encode())
                else:
                    self.reply(pc.frame(), 'image/png')
            except (RuntimeError, ValueError, OSError) as err:
                self.send_error(409, str(err))
        else:
            self.send_error(404)

    def do_POST(self):
        with self.lock:
            self.control()

    def control(self):
        pc = self.server.pc
        try:
            size = int(self.headers.get('Content-Length', 0))
            if self.headers.get('Content-Type') != 'application/json' or not 0 < size <= 2048:
                raise ValueError('Expected a small JSON request')
            data = json.loads(self.rfile.read(size))
            if self.path == '/engine':
                pc.set_engine(data)
            elif self.path == '/trace':
                rtl.advance(pc, 256, capture=True)
                return self.reply((pc.directory / 'bus.vcd').read_bytes(), 'text/plain')
            elif self.path == '/on':
                pc.start(data)
            elif self.path == '/off':
                pc.stop()
            elif self.path == '/reset':
                if pc.engine == 'rtl':
                    if not pc.process:
                        raise ValueError('Power is off')
                    pc.stop()
                    pc.start(pc.selected)
                else:
                    pc.command('system_reset')
            elif self.path == '/key' and isinstance(data, str):
                if pc.engine == 'rtl':
                    rtl.type_key(pc, data)
                else:
                    pc.command('send-key', keys=[dict(type='qcode', data=data)])
            else:
                raise ValueError('Unknown operation')
            self.reply(json.dumps(pc.state()).encode())
        except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as err:
            self.reply(json.dumps(dict(error=str(err))).encode(), status=409)

    def log_request(self, code='-', size='-'):
        if self.path != '/frame':
            super().log_request(code, size)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('family', choices=BOARDS)
    parser.add_argument('--port', type=int, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--floppy', type=Path)
    mode.add_argument('--rtl', action='store_true', help='Build and start with repository RTL')
    args = parser.parse_args()
    if args.rtl:
        subprocess.run([ROOT / 'build_rtl.sh', *rtl.MODELS[args.family].values()], check=True)
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(('127.0.0.1', args.port), Panel) as server:
        server.pc = PC(args.family, Path(tmp), args.floppy)
        if args.rtl:
            server.pc.set_engine('rtl')
        print(f'Open http://127.0.0.1:{args.port}/')
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            server.pc.stop()
