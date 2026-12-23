#!/usr/bin/env python3
"""Start the real host/server.py on the built RTL and exercise its HTTP API."""
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
PORT = int(os.environ.get('SG1000_TEST_PORT', 18103))
BASE = f'http://127.0.0.1:{PORT}'


def call(path, body=None, raw=None, headers=None):
    data = raw if raw is not None else (None if body is None else json.dumps(body).encode())
    request = urllib.request.Request(BASE + path, data=data, headers=headers or {})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


def api(path, body=None, **kwargs):
    status, data = call(path, body, **kwargs)
    return status, json.loads(data)


def control(**body):
    status, reply = api('/api/control', body)
    assert status == 200, (body, status, reply)
    return reply


def main():
    server = subprocess.Popen(
        [sys.executable, str(SYSTEM / 'host/server.py'), '--port', str(PORT),
         '--bind', '127.0.0.1'], stdout=subprocess.DEVNULL)
    try:
        for _ in range(100):
            try:
                if api('/api/health')[1]['ok']:
                    break
            except OSError:
                time.sleep(0.1)
        else:
            raise AssertionError('server did not start')

        status, page = call('/')
        assert status == 200 and b'Sega SG-1000' in page
        assert 'diagnostic.sg' in api('/api/roms')[1]['roms']

        state = control(action='FRAMES', frames=30)
        assert state['frames'] == 30 and not state['fault'], state['frames']
        assert len(state['screen']) == 2 * 256 * 192
        assert len(set(state['screen'][1::2])) >= 2, 'blank screen after 30 frames'
        audio = api('/api/audio')[1]
        assert audio['rate'] == 44744 and len(audio['samples']) > 40000

        assert control(action='PAD', p1=17, p2=0)
        control(action='PAUSE', value=True)
        control(action='FRAMES', frames=2)
        control(action='PAUSE', value=False)
        assert control(action='RESET')['frames'] == 0

        control(action='RUN', value=True)
        time.sleep(1.5)
        running = api('/api/state')[1]
        assert running['running'] and running['frames'] > 5, running['frames']
        assert not control(action='RUN', value=False)['running']

        assert api('/waveform.fst')[0] == 404
        state = control(action='CAPTURE', cycles=2000)
        assert state['captureVersion'] == 1
        status, wave = call('/waveform.fst')
        assert status == 200 and len(wave) > 500

        rom = (SYSTEM / 'work/roms/diagnostic.sg').read_bytes()
        status, state = api('/api/cart', raw=rom)
        assert status == 200 and state['frames'] == 0, (status, state)
        assert control(action='CART', name='diagnostic.sg')['frames'] == 0

        for body in ({'action': 'PAD', 'p1': 64}, {'action': 'PAUSE', 'value': 1},
                     {'action': 'FRAMES', 'frames': 0}, {'action': 'CART', 'name': '../x.sg'},
                     {'action': 'CAPTURE', 'cycles': True}, {'action': 'QUIT'}, {}):
            status = api('/api/control', body)[0]
            assert status == 400, (body, status)
        assert api('/api/cart', raw=bytes(49153))[0] == 413
        assert api('/api/control', {'action': 'RESET'},
                   headers={'Origin': 'http://example.invalid'})[0] == 403
        assert api('/api/nothing')[0] == 404
        print('PASS: SG-1000 backend API')
    finally:
        server.send_signal(2)
        server.wait(timeout=20)


if __name__ == '__main__':
    main()
