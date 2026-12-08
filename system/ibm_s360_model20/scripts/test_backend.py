#!/usr/bin/env python3
"""End-to-end backend test for IBM System/360 Model 20 web front panel and FST capture."""
import json, os, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORT = int(os.environ.get('MODEL20_TEST_PORT', '18320'))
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
        env={**os.environ, 'MODEL20_PORT': str(PORT)},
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
        assert st == 200 and b'SYSTEM/360 MODEL 20' in html
        _, _, raw = req('/api/panel', {'action': 'DEMO'})
        s = json.loads(raw)
        assert s['lamps']['wait'] and not s['lamps']['check'], s
        assert s['gprs']['R9'] == '002A' and s['gprs']['R10'] == '0054', s
        assert 'M20!' in s['printer'], s
        _, _, raw = req('/api/capture', {'cycles': 100})
        assert json.loads(raw)['captureVersion'] == 1
        st, hdrs, fst = req('/waveform.fst')
        assert st == 200 and len(fst) > 128
        # Security: reject newline injection
        try:
            req('/api/panel', {'action': 'DISPLAY', 'addr': '0000\nQUIT'})
            assert False, 'Expected HTTP 400'
        except urllib.error.HTTPError as e:
            assert e.code == 400
        print('IBM S360 MODEL 20 HOST BACKEND TESTS PASSED')
    finally:
        proc.terminate(); proc.wait(timeout=5)


if __name__ == '__main__':
    main()
