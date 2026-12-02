#!/usr/bin/env python3
"""End-to-end backend test for the IBM System/360 Model 30 web server, host media bridge, and FST waveform capture."""
import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORT = int(os.environ.get('MODEL30_TEST_PORT', '18360'))
BASE = f'http://127.0.0.1:{PORT}'


def req(path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json'} if data is not None else {}
    r = urllib.request.Request(BASE + path, data=data, headers=headers)
    with urllib.request.urlopen(r, timeout=10) as resp:
        return resp.status, dict(resp.headers), resp.read()


def wait_ready():
    for _ in range(50):
        try:
            st, _, raw = req('/api/health')
            if st == 200 and json.loads(raw)['ok']:
                return
        except Exception:
            time.sleep(0.1)
    raise RuntimeError('Model 30 web server did not become ready')


def main():
    proc = subprocess.Popen(
        [sys.executable, str(ROOT / 'host/server.py')],
        env={**os.environ, 'MODEL30_PORT': str(PORT)},
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        wait_ready()

        # 1. Static frontend served
        st, _, html = req('/')
        assert st == 200 and b'SYSTEM/360 MODEL 30' in html, 'Frontend HTML missing'

        # 2. Front panel ALTER/DISPLAY + START + WAIT + INTERRUPT
        st, _, raw = req('/api/panel', {'action': 'SYSRESET'})
        s = json.loads(raw)
        assert s['lamps']['manual'] and not s['lamps']['system'], 'Expected MANUAL after SYSRESET'

        for a, d in [
            ('000058', '00000000'), ('00005C', '00000120'),
            ('000110', '01020000'), ('000114', '00000108'),
            ('000100', '82000110'),
            ('000120', '41100300'), ('000124', '50100200'), ('000128', '47F00128'),
            ('000200', '00000000'),
        ]:
            req('/api/panel', {'action': 'ALTER', 'addr': a, 'data': d})

        _, _, raw = req('/api/panel', {'action': 'DISPLAY', 'addr': '000100'})
        assert json.loads(raw)['panelData'] == '82000110', 'DISPLAY readback mismatch'

        _, _, raw = req('/api/panel', {'action': 'START'})
        assert json.loads(raw)['lamps']['wait'], 'Expected WAIT lamp after LPSW'

        _, _, raw = req('/api/panel', {'action': 'INTERRUPT'})
        s = json.loads(raw)
        assert s['lamps']['system'] and not s['lamps']['wait'], 'INTERRUPT did not wake CPU'

        req('/api/panel', {'action': 'STOP'})
        _, _, raw = req('/api/panel', {'action': 'DISPLAY', 'addr': '000200'})
        assert json.loads(raw)['panelData'] == '00000300', 'Interrupt handler sentinel mismatch'

        # 3. Card IPL (0x00C) -> 1052 Console + 2540 Punch
        req('/api/panel', {'action': 'SYSRESET'})
        req('/api/panel', {'action': 'CLEAR_OUT'})
        req('/api/media', {'kind': 'DEMO_CARD'})
        _, _, raw = req('/api/panel', {'action': 'LOAD', 'unit': '00C'})
        s = json.loads(raw)
        assert not s['lamps']['load'], 'Card IPL did not finish'
        assert 'CARD' in s['console'], f'Expected CARD on 1052 console, got {s["console"]!r}'
        assert 'CARD' in s['punch'] and s['media']['punchedCards'] == 1, 'Expected CARD on 2540 punch'

        # 4. Disk IPL (0x190) -> 2311 R3 -> 1403 Printer
        req('/api/panel', {'action': 'SYSRESET'})
        req('/api/panel', {'action': 'CLEAR_OUT'})
        req('/api/media', {'kind': 'DEMO_DISK'})
        _, _, raw = req('/api/panel', {'action': 'LOAD', 'unit': '190'})
        s = json.loads(raw)
        assert 'M30DISK!' in s['printer'], f'Expected M30DISK! on 1403 printer, got {s["printer"]!r}'

        # 5. Tape IPL (0x180) -> 1403 Printer with Form Feed + FST Waveform Capture
        req('/api/panel', {'action': 'SYSRESET'})
        req('/api/panel', {'action': 'CLEAR_OUT'})
        req('/api/media', {'kind': 'DEMO_TAPE'})
        _, _, raw = req('/api/panel', {'action': 'LOAD', 'unit': '180'})
        s = json.loads(raw)
        assert 'S360/30!' in s['printer'] and s['media']['formFeeds'] >= 1, (
            f'Expected S360/30! + FF on 1403 printer, got {s["printer"]!r}'
        )

        # 6. FST Waveform Capture
        _, _, raw = req('/api/capture', {'cycles': 300})
        s = json.loads(raw)
        assert s['captureVersion'] == 1, 'Expected captureVersion == 1'
        st, hdrs, fst = req('/waveform.fst')
        assert st == 200 and len(fst) > 256, f'Expected non-empty FST waveform, got {len(fst)} bytes'
        assert hdrs.get('X-Waveform-Version') == '1', 'Missing X-Waveform-Version header'

        print(f'IBM S360 MODEL 30 BACKEND & WAVEFORM TESTS PASSED (FST={len(fst)} bytes)')
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()


if __name__ == '__main__':
    main()
