"""Drive the simulator binary over the line protocol (system/HOST.md)."""
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / 'work/obj/Vdatapoint_2200_top'
HZ = 4_920_000


class Machine:
    def __init__(self, binary=BINARY, env=None):
        self.p = subprocess.Popen([str(binary)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, env=env)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def close(self):
        if self.p.poll() is None:
            self.p.stdin.write('QUIT\n')
            self.p.stdin.flush()
            self.p.wait(20)

    def __call__(self, line):
        self.p.stdin.write(line + '\n')
        self.p.stdin.flush()
        reply = json.loads(self.p.stdout.readline())
        if 'error' in reply:
            raise RuntimeError(f'{line}: {reply["error"]}')
        return reply

    def seconds(self, s):
        return self(f'RUN {int(s * HZ)}')

    def text(self):
        return [line.rstrip() for line in self('TEXT')['text']]

    def screen(self):
        return '\n'.join(self.text()).rstrip()

    def wait_for(self, text, seconds, slice_s=0.1):
        """Run until `text` is on the screen; False if it never appears."""
        for _ in range(int(seconds / slice_s)):
            if text in self.screen():
                return True
            self.seconds(slice_s)
        return text in self.screen()

    def type(self, keys, gap=0.12):
        for k in keys:
            self(f'KEY {ord(k) if isinstance(k, str) else k}')
            self.seconds(gap)

    def mem(self, address, count):
        return bytes.fromhex(self(f'MEM {address} {count}')['mem'])

    def tape(self, deck, path, protect=0, auto=0):
        return self(f'TAPE {deck} {protect} {auto} {path}')
