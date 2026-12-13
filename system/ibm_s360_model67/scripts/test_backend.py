#!/usr/bin/env python3
"""End-to-end backend test for IBM System/360 Model 67 web front panel and FST capture."""
import json, os, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORT = int(os.environ.get('MODEL67_TEST_PORT', '18367'))
BASE = f'http://127.0.0.1:{PORT}'


def req(path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json'} if data is not None else {}
    r = urllib.request.Request(BASE + path, data=data, headers=headers)
    with urllib.request.urlopen(r, timeout=10) as resp:
        return resp.status, dict(resp.headers), resp.read()


def main():
    proc = subprocess.Popen(
        [sys.executable, str(ROOT / 'host/server.py')],
        env={**os.environ, 'MODEL67_PORT': str(PORT)},
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        for _ in range(50):
            try:
                st, _, raw = req('/api/health')
                if st == 200 and json.loads(raw)['ok']:
                    break
            except Exception:
                time.sleep(0.1)
        st, _, html = req('/')
        assert st == 200 and b'SYSTEM/360 MODEL 67' in html
        _, _, raw = req('/api/panel', {'action': 'DEMO_CARD'})
        s = json.loads(raw)
        assert s['lamps']['wait'] and not s['lamps']['load'], s
        assert s['gprs'][1] == '00000030' and s['fprs'][0] == '4140000000000000', s
        assert 'S360' in s['printer'] and 'OK' in s['console'], s
        assert 'HI' in s['t2741'], s
        _, _, raw = req('/api/dat', {'action': 'XLATE', 'va': '000345'})
        assert json.loads(raw)['dat']['pa'] == '00A345'
        _, _, raw = req('/api/dat', {'action': 'XLATE', 'va': '000789'})
        d = json.loads(raw)['dat']
        assert d['pa'] == '00A789' and d['hit'], d
        _, _, raw = req('/api/capture', {'cycles': 100})
        assert json.loads(raw)['captureVersion'] == 1
        st, hdrs, fst = req('/waveform.fst')
        assert st == 200 and len(fst) > 128
        try:
            req('/api/panel', {'action': 'DISPLAY', 'addr': '0000\nQUIT'})
            assert False, 'Expected HTTP 400'
        except urllib.error.HTTPError as e:
            assert e.code == 400
        print('IBM S360 MODEL 67 HOST BACKEND TESTS PASSED')
    finally:
        proc.terminate(); proc.wait(timeout=5)


if __name__ == '__main__':
    main()
