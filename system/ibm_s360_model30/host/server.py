#!/usr/bin/env python3
"""Local HTTP front panel, host media bridge, and Surfer waveform server for IBM System/360 Model 30."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import re
import subprocess
import threading
from pathlib import Path
from urllib.parse import urlsplit, unquote

ROOT = Path(__file__).resolve().parents[1]
SURFER_ROOT = Path('/opt/surfer/webapp')

_HEX_RE = re.compile(r'^[0-9A-Fa-f]+$')


def _validate_hex(value: object, max_digits: int, field: str, allow_empty: bool = False) -> str:
    s = str(value).strip()
    if not s:
        if allow_empty:
            return ''
        raise ValueError(f'Missing {field}')
    if len(s) > max_digits or not _HEX_RE.fullmatch(s):
        raise ValueError(f'Invalid hex {field}')
    return s.upper()


def _validate_int(value: object, lo: int, hi: int, field: str) -> int:
    if isinstance(value, bool):
        raise ValueError(f'Invalid {field}')
    s = str(value).strip()
    try:
        n = int(s, 0)
    except ValueError as exc:
        raise ValueError(f'Invalid integer {field}') from exc
    if n < lo or n > hi:
        raise ValueError(f'{field} out of range [{lo}, {hi}]')
    return n


# ASCII -> EBCDIC (CP037) helper for 1052 Console operator input
ASCII_TO_EBCDIC = {
    ' ': 0x40, '!': 0x5A, '"': 0x7F, '#': 0x7B, '$': 0x5B, '%': 0x6C, '&': 0x50,
    "'": 0x7D, '(': 0x4D, ')': 0x5D, '*': 0x5C, '+': 0x4E, ',': 0x6B, '-': 0x60,
    '.': 0x4B, '/': 0x61, ':': 0x7A, ';': 0x5E, '<': 0x4C, '=': 0x7E, '>': 0x6E,
    '?': 0x6F, '@': 0x7C, '_': 0x6D,
}
for _i, _ch in enumerate('ABCDEFGHI'):
    ASCII_TO_EBCDIC[_ch] = 0xC1 + _i
    ASCII_TO_EBCDIC[_ch.lower()] = 0x81 + _i
for _i, _ch in enumerate('JKLMNOPQR'):
    ASCII_TO_EBCDIC[_ch] = 0xD1 + _i
    ASCII_TO_EBCDIC[_ch.lower()] = 0x91 + _i
for _i, _ch in enumerate('STUVWXYZ'):
    ASCII_TO_EBCDIC[_ch] = 0xE2 + _i
    ASCII_TO_EBCDIC[_ch.lower()] = 0xA2 + _i
for _i, _ch in enumerate('0123456789'):
    ASCII_TO_EBCDIC[_ch] = 0xF0 + _i


def ascii_to_ebcdic_hex(text: str) -> str:
    return ''.join(f'{ASCII_TO_EBCDIC.get(ch, 0x40):02X}' for ch in text)


class Simulator:
    def __init__(self):
        self.lock = threading.RLock()
        self.running = False
        self.cards_queued = 0
        port = os.environ.get('MODEL30_PORT', '8080')
        (ROOT / 'work').mkdir(parents=True, exist_ok=True)
        self.waveform_path = ROOT / 'work' / f'model30-waveform-{port}.fst'
        self.log = (ROOT / 'work/server_simulator.log').open('w')
        self.process = subprocess.Popen(
            [str(ROOT / 'work/obj/Vibm_s360_model30')],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log,
            text=True, bufsize=1,
            env={**os.environ, 'MODEL30_FST_PATH': str(self.waveform_path)})

    def command(self, cmd: str):
        if '\n' in cmd or '\r' in cmd:
            raise ValueError('Control characters not permitted in simulator command')
        with self.lock:
            if cmd == 'POLL':
                cmd = 'RUN 4000' if self.running else 'STATE'
            if self.process.poll() is not None:
                raise RuntimeError('RTL simulator exited; inspect work/server_simulator.log')
            self.process.stdin.write(cmd + '\n')
            self.process.stdin.flush()
            line = self.process.stdout.readline()
            if not line:
                raise RuntimeError('RTL simulator returned no state')
            state = json.loads(line)
            self.running = bool(state['lamps']['system'] or state['lamps']['wait'] or
                                (state['lamps']['load'] and not state['lamps']['manual']))
            self.cards_queued = int(state.get('cardsQueued', 0))
            return state

    def waveform(self):
        with self.lock:
            state = self.command('STATE')
            if not state['captureVersion'] or not self.waveform_path.exists():
                return None, 0
            return self.waveform_path.read_bytes(), state['captureVersion']

    def close(self):
        if self.process.poll() is None:
            try:
                self.process.stdin.write('QUIT\n')
                self.process.stdin.flush()
                self.process.wait(timeout=5)
            except Exception:
                self.process.terminate()
                self.process.wait(timeout=5)
        self.log.close()


def main():
    sim = Simulator()
    host = os.environ.get('MODEL30_HOST', '127.0.0.1')
    port = int(os.environ.get('MODEL30_PORT', '8080'))

    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(ROOT / 'host/web'), **kwargs)

        def log_message(self, fmt, *args):
            pass

        def translate_path(self, path):
            name = unquote(urlsplit(path).path)
            if name.startswith('/surfer/'):
                candidate = (SURFER_ROOT / name[len('/surfer/'):]).resolve()
                if not candidate.is_relative_to(SURFER_ROOT):
                    return str(SURFER_ROOT / 'not-found')
                return str(candidate)
            return super().translate_path(path)

        def send(self, payload, status=200, kind='application/json', version=None, head=False):
            data = json.dumps(payload).encode() if kind == 'application/json' else payload
            self.send_response(status)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(data)))
            self.send_header('Cache-Control', 'no-store')
            if version is not None:
                self.send_header('X-Waveform-Version', str(version))
            self.end_headers()
            if not head:
                self.wfile.write(data)

        def _check_post_security(self) -> bool:
            ctype = (self.headers.get('Content-Type') or '').split(';', 1)[0].strip().lower()
            if ctype != 'application/json':
                self.send({'error': 'Content-Type must be application/json'}, 415)
                return False
            origin = self.headers.get('Origin')
            if origin is not None:
                parsed = urlsplit(origin)
                req_host = (self.headers.get('Host') or f'{host}:{port}').lower()
                allowed_hosts = {req_host, f'127.0.0.1:{port}', f'localhost:{port}'}
                if parsed.scheme not in ('http', 'https') or (parsed.netloc or '').lower() not in allowed_hosts:
                    self.send({'error': 'Cross-origin POST rejected'}, 403)
                    return False
            return True

        def read_json(self):
            length = int(self.headers.get('Content-Length', '0'))
            if length < 0 or length > 1_048_576:
                raise ValueError('Request body too large')
            raw = self.rfile.read(length) if length > 0 else b'{}'
            obj = json.loads(raw.decode() or '{}')
            if not isinstance(obj, dict):
                raise ValueError('JSON body must be an object')
            return obj

        def serve_waveform(self, head=False):
            data, version = sim.waveform()
            if data is None:
                self.send({'error': 'Capture a waveform first'}, 404, head=head)
            else:
                self.send(data, kind='application/octet-stream', version=version, head=head)

        def do_HEAD(self):
            if urlsplit(self.path).path == '/waveform.fst':
                self.serve_waveform(head=True)
            else:
                super().do_HEAD()

        def do_GET(self):
            path = urlsplit(self.path).path
            try:
                if path == '/waveform.fst':
                    self.serve_waveform()
                elif path == '/api/state':
                    self.send(sim.command('POLL'))
                elif path == '/api/health':
                    self.send({'ok': sim.process.poll() is None, 'surfer': SURFER_ROOT.exists()})
                else:
                    super().do_GET()
            except Exception as exc:
                self.send({'error': str(exc)}, 500)

        def do_POST(self):
            path = urlsplit(self.path).path
            if not self._check_post_security():
                return
            try:
                body = self.read_json()
                if path == '/api/panel':
                    action = str(body.get('action', '')).strip().upper()
                    if action in ('SYSRESET', 'START', 'STOP', 'INTERRUPT', 'CLEAR_OUT'):
                        self.send(sim.command(action))
                    elif action == 'LOAD':
                        unit = _validate_hex(body.get('unit', '00C'), 3, 'unit')
                        self.send(sim.command(f'LOAD {unit}'))
                    elif action == 'DISPLAY':
                        addr = _validate_hex(body.get('addr', '000000'), 6, 'addr')
                        self.send(sim.command(f'DISPLAY {addr}'))
                    elif action == 'ALTER':
                        addr = _validate_hex(body.get('addr', '000000'), 6, 'addr')
                        data = _validate_hex(body.get('data', '00000000'), 8, 'data')
                        with sim.lock:
                            st = sim.command('STATE')
                            if not st['lamps']['manual']:
                                self.send({'error': 'ALTER requires MANUAL state (press STOP first)'}, 409)
                                return
                            self.send(sim.command(f'ALTER {addr} {data}'))
                    elif action == 'RUN':
                        cycles = _validate_int(body.get('cycles', 1000), 1, 200000, 'cycles')
                        self.send(sim.command(f'RUN {cycles}'))
                    else:
                        self.send({'error': f'Unknown panel action: {action}'}, 400)
                elif path == '/api/console':
                    text = str(body.get('text', ''))
                    self.send(sim.command(f'CONIN {ascii_to_ebcdic_hex(text)}'))
                elif path == '/api/media':
                    kind = str(body.get('kind', '')).strip().upper()
                    if kind in ('DEMO_CARD', 'DEMO_DISK', 'DEMO_TAPE'):
                        self.send(sim.command(kind))
                    elif kind == 'CARD_HEX':
                        hx = _validate_hex(body.get('hex', ''), 160, 'hex', allow_empty=True)
                        with sim.lock:
                            st = sim.command('STATE')
                            if int(st.get('media', {}).get('cardsQueued', 0)) >= 4:
                                self.send({'error': '2540 card reader hopper is full (max 4 cards)'}, 409)
                                return
                            self.send(sim.command(f'CARD_HEX {hx}'))
                    elif kind == 'CARD_TEXT':
                        hx = ascii_to_ebcdic_hex(str(body.get('text', ''))[:80])
                        with sim.lock:
                            st = sim.command('STATE')
                            if int(st.get('media', {}).get('cardsQueued', 0)) >= 4:
                                self.send({'error': '2540 card reader hopper is full (max 4 cards)'}, 409)
                                return
                            self.send(sim.command(f'CARD_HEX {hx}'))
                    elif kind == 'DISK_HEX':
                        off = _validate_int(body.get('offset', 0), 0, 1048575, 'offset')
                        hx = _validate_hex(body.get('hex', ''), 32768, 'hex', allow_empty=True)
                        self.send(sim.command(f'DISK_HEX {off} {hx}'))
                    elif kind == 'TAPE_HEX':
                        off = _validate_int(body.get('offset', 0), 0, 1048575, 'offset')
                        hx = _validate_hex(body.get('hex', ''), 32768, 'hex', allow_empty=True)
                        self.send(sim.command(f'TAPE_HEX {off} {hx}'))
                    elif kind == 'RING':
                        v = 1 if body.get('enabled', True) else 0
                        self.send(sim.command(f'RING {v}'))
                    elif kind == 'EOF_KEY':
                        v = 1 if body.get('enabled', False) else 0
                        self.send(sim.command(f'EOF_KEY {v}'))
                    else:
                        self.send({'error': f'Unknown media kind: {kind}'}, 400)
                elif path == '/api/capture':
                    cycles = _validate_int(body.get('cycles', 400), 1, 200000, 'cycles')
                    self.send(sim.command(f'CAPTURE {cycles}'))
                else:
                    self.send({'error': 'Not found'}, 404)
            except ValueError as exc:
                self.send({'error': str(exc)}, 400)
            except Exception as exc:
                self.send({'error': str(exc)}, 500)

    server = ThreadingHTTPServer((host, port), Handler)
    print(f'IBM System/360 Model 30 web front panel listening on http://{host}:{port}', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        sim.close()


if __name__ == '__main__':
    main()
