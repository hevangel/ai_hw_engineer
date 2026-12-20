#!/usr/bin/env python3
"""Local HTTP front panel and FST waveform server for IBM System/360 Model 67."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import re
import subprocess
import threading
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
WEB_DIR = Path(__file__).resolve().parent / 'web'
SURFER_ROOT = Path('/opt/surfer/webapp')
SIM_BIN = ROOT / 'work/obj/Vibm_s360_model67'
FST_PATH = ROOT / 'work/waveform.fst'
_HEX_RE = re.compile(r'^[0-9A-Fa-f]+$')


def _hex(val, max_d, field):
    s = str(val).strip()
    if not s or len(s) > max_d or not _HEX_RE.fullmatch(s):
        raise ValueError(f'Invalid hex {field}')
    return s.upper()


class SimBridge:
    def __init__(self):
        self.lock = threading.Lock()
        self.proc = subprocess.Popen(
            [str(SIM_BIN)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, bufsize=1
        )
        self.capture_ver = 0

    def cmd(self, line: str) -> dict:
        if '\n' in line or '\r' in line:
            raise ValueError('Invalid newline')
        with self.lock:
            self.proc.stdin.write(line + '\n')
            self.proc.stdin.flush()
            out = self.proc.stdout.readline()
            if not out:
                raise RuntimeError('Simulator terminated')
            d = json.loads(out)
            self.capture_ver = d.get('captureVersion', self.capture_ver)
            return d

    def close(self):
        try:
            self.proc.stdin.write('QUIT\n'); self.proc.stdin.flush()
            self.proc.wait(timeout=2)
        except Exception:
            self.proc.kill()


BRIDGE = None


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(WEB_DIR), **kwargs)

    def log_message(self, fmt, *args):
        pass

    def _send_json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        p = urlsplit(self.path).path
        if p == '/api/health':
            return self._send_json(200, {'ok': True, 'model': '67'})
        if p == '/api/state':
            return self._send_json(200, BRIDGE.cmd('STATE'))
        if p == '/waveform.fst':
            if not FST_PATH.exists():
                return self._send_json(404, {'error': 'No waveform captured yet'})
            data = FST_PATH.read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('X-Waveform-Version', str(BRIDGE.capture_ver))
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if p.startswith('/surfer/') and SURFER_ROOT.exists():
            rel = p[len('/surfer/'):] or 'index.html'
            target = (SURFER_ROOT / rel).resolve()
            if str(target).startswith(str(SURFER_ROOT.resolve())) and target.is_file():
                data = target.read_bytes()
                self.send_response(200)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
        return super().do_GET()

    def do_POST(self):
        p = urlsplit(self.path).path
        ctype = self.headers.get('Content-Type', '')
        if 'application/json' not in ctype:
            return self._send_json(415, {'error': 'Content-Type must be application/json'})
        origin = self.headers.get('Origin')
        if origin and not (origin.startswith('http://127.0.0.1') or origin.startswith('http://localhost')):
            return self._send_json(403, {'error': 'Forbidden Origin'})
        length = int(self.headers.get('Content-Length', '0'))
        try:
            body = json.loads(self.rfile.read(length).decode() or '{}')
            if p == '/api/panel':
                act = str(body.get('action', '')).upper()
                if act in ('SYSRESET', 'START', 'STOP', 'INTERRUPT', 'DEMO_CARD'):
                    return self._send_json(200, BRIDGE.cmd(act))
                if act == 'DISPLAY':
                    return self._send_json(200, BRIDGE.cmd(f"DISPLAY {_hex(body.get('addr', ''), 6, 'addr')}"))
                if act == 'ALTER':
                    return self._send_json(200, BRIDGE.cmd(f"ALTER {_hex(body.get('addr', ''), 6, 'addr')} {_hex(body.get('data', ''), 8, 'data')}"))
                return self._send_json(400, {'error': 'Unknown action'})
            if p == '/api/dat':
                act = str(body.get('action', '')).upper()
                if act == 'XLATE':
                    return self._send_json(200, BRIDGE.cmd(f"DAT_XLATE {_hex(body.get('va', ''), 6, 'va')}"))
                if act == 'PURGE':
                    return self._send_json(200, BRIDGE.cmd('DAT_PURGE'))
                return self._send_json(400, {'error': 'Unknown DAT action'})
            if p == '/api/capture':
                cyc = int(body.get('cycles', 200))
                if not (10 <= cyc <= 20000):
                    raise ValueError('cycles out of range')
                return self._send_json(200, BRIDGE.cmd(f'CAPTURE {FST_PATH} {cyc}'))
            return self._send_json(404, {'error': 'Not found'})
        except ValueError as e:
            return self._send_json(400, {'error': str(e)})


def main():
    global BRIDGE
    port = int(os.environ.get('MODEL67_PORT', '8367'))
    BRIDGE = SimBridge()
    srv = ThreadingHTTPServer(('127.0.0.1', port), Handler)
    print(f'IBM System/360 Model 67 server listening on http://127.0.0.1:{port}', flush=True)
    try:
        srv.serve_forever()
    finally:
        BRIDGE.close()


if __name__ == '__main__':
    main()
