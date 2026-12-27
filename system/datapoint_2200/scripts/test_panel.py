#!/usr/bin/env python3
"""The panel server end to end: a cassette made here boots, types and is saved."""
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'tests')]
from test_devices import COM1, COM2, COM3, CRT, DATA, INPUT, STATUS, WRITE, Asm, check   # noqa: E402

PORT = int(os.environ.get('TEST_PORT', '18220'))
BASE = f'http://127.0.0.1:{PORT}'


def call(path, body=None):
    data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
    with urllib.request.urlopen(BASE + path, data, timeout=30) as reply:
        raw = reply.read()
        return json.loads(raw) if reply.headers['Content-Type'] == 'application/json' else raw


def refused(status, *args):
    try:
        call(*args)
    except urllib.error.HTTPError as error:
        check(error.code == status, f'{args}: {error.code}')
        return
    raise AssertionError(f'{args} was accepted')


def echo_tape():
    """Echo keys to the top line; HALT on ENTER."""
    a = Asm(org=0).device(CRT).ex(COM3, 0).ex(COM1, 0x10)(0o026, 0)
    a.at('loop').wait(2)(DATA, INPUT, STATUS, 0o310, 0o074, 13, 0o150, 'end')
    a.wait(1)(0o302, COM2).wait(1)(0o301, WRITE, 0o302, 0o004, 1, 0o320, 0o104, 'loop')
    a.at('end')(0)
    code = bytes(a.image()[:len(a.code)])
    return len(code).to_bytes(4, 'little') + code + len(code).to_bytes(4, 'little')


def main():
    server = subprocess.Popen([sys.executable, str(ROOT / 'host/server.py'), '--port', str(PORT), '--bind', '127.0.0.1'],
                              stdout=subprocess.PIPE, text=True)
    try:
        server.stdout.readline()
        check(call('/api/health')['ok'], 'health')
        call('/api/control', {'action': 'SPEED', 'percent': 0})
        tape = echo_tape()
        state = call('/api/tape?deck=1&name=echo.tap', tape)
        check(state['names'][0] == 'echo.tap' and state['decks'][0]['loaded'], state)
        call('/api/control', {'action': 'RESTART'})
        for _ in range(100):
            time.sleep(0.1)
            state = call('/api/state')
            if state['running_light'] and not state['rebooting']:
                break
        check(state['running_light'], f'the cassette did not boot: {state}')
        for key in b'Hi!':
            call('/api/control', {'action': 'KEY', 'keys': [key]})
            time.sleep(0.2)
        dots = call('/api/screen')['dots']
        check(dots[:10] == '7f0808087f' and dots[10:20] == '00447d4000', dots[:30])
        call('/api/control', {'action': 'KEY', 'keys': [13]})
        time.sleep(0.2)
        check(call('/api/state')['halt_light'], 'ENTER halts')
        check(call('/api/cassette?deck=1') == tape, 'the saved image is the one mounted')
        call('/api/control', {'action': 'RUN', 'value': False})
        call('/api/control', {'action': 'POKE', 'address': 4096, 'value': 0o252})
        check(call('/api/memory?address=4096&count=1')['mem'] == 'aa', 'memory')
        before = call('/api/state')
        after = call('/api/control', {'action': 'CAPTURE', 'cycles': 2000})
        check(after['cycles'] == before['cycles'] + 2000 and after['captureVersion'] == 1, after)
        check(len(call('/waveform.fst')) > 1000, 'waveform')
        call('/api/control', {'action': 'RUN_KEY'})
        call('/api/control', {'action': 'POWER'})
        call('/api/control', {'action': 'RESTART'})
        check(call('/api/control', {'action': 'UNTIL', 'address': 0})['hit'], 'the boot enters at address 0')
        check(not call('/api/control', {'action': 'UNTIL', 'address': 8000})['hit'], 'address 8000 is never fetched')
        refused(400, '/api/control', {'action': 'KEY', 'keys': [200]})
        refused(400, '/api/control', {'action': 'NOPE'})
        refused(400, '/api/tape?deck=1', b'not a tape image')
        refused(400, '/api/tape?deck=3', tape)
        refused(400, '/api/memory?address=9000')
        check(call('/api/control', {'action': 'EJECT', 'deck': 1})['decks'][0]['loaded'] == 0, 'eject')
        refused(400, '/api/cassette?deck=1')
    finally:
        server.terminate()
        server.wait(20)
    print('Panel: cassette upload, restart, keys, screen, save, memory, capture and refusals pass')


if __name__ == '__main__':
    main()
