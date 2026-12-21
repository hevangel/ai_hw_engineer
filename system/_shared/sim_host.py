#!/usr/bin/env python3
"""Shared web-panel host for system RTL simulators.

The convention this module implements is written down in ``system/HOST.md``.
In short, a system's ``host/server.py`` starts one persistent simulator
process, talks to it with one command line in and one JSON line out, and
serves a static browser panel plus a small JSON API from the Python standard
library. A background ``Runner`` keeps the simulator running in batches sized
by wall-clock time, so emulated speed does not depend on how often the browser
polls.

Only the Python standard library is used; the module runs in the project image
and on a bare host alike.
"""
from __future__ import annotations

import contextlib
import json
import os
import subprocess
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Callable, Iterable, Mapping
from urllib.parse import unquote, urlsplit

SURFER_ROOT = Path(os.environ.get('SURFER_WEBAPP', '/opt/surfer/webapp'))
MAX_CONTROL_BYTES = 4096


class SimulatorError(RuntimeError):
    """The simulator rejected a command, exited, or broke the protocol."""


class Simulator:
    """One persistent simulator process speaking the HOST.md line protocol.

    Every exchange is one command line written to stdin and one JSON object
    line read from stdout, under a lock so concurrent HTTP threads cannot
    interleave replies. A reply carrying ``"error"`` raises SimulatorError.
    """

    def __init__(self, argv: Iterable[str], *, cwd: Path | None = None,
                 env: Mapping[str, str] | None = None, log_path: Path | None = None):
        self.lock = threading.RLock()
        self._waiting = 0
        self._waiting_lock = threading.Lock()
        self.log = open(log_path, 'w', encoding='utf-8') if log_path else subprocess.DEVNULL
        self.process = subprocess.Popen(
            [str(arg) for arg in argv], cwd=cwd, env={**os.environ, **(env or {})},
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log,
            text=True, bufsize=1)

    @property
    def waiting(self) -> int:
        """Callers queued for the lock; the Runner yields to them."""
        return self._waiting

    @contextlib.contextmanager
    def turn(self):
        """Hold the protocol lock for a multi-command exchange."""
        with self._waiting_lock:
            self._waiting += 1
        try:
            self.lock.acquire()
        finally:
            with self._waiting_lock:
                self._waiting -= 1
        try:
            yield
        finally:
            self.lock.release()

    def alive(self) -> bool:
        return self.process.poll() is None

    def command(self, line: str) -> dict:
        if '\n' in line or '\r' in line:
            raise ValueError('a command is one line')
        with self.turn():
            if not self.alive():
                raise SimulatorError('RTL simulator exited; inspect its log in work/')
            self.process.stdin.write(line + '\n')
            self.process.stdin.flush()
            reply = self.process.stdout.readline()
            if not reply:
                raise SimulatorError('RTL simulator closed its output')
            try:
                state = json.loads(reply)
            except json.JSONDecodeError as error:
                raise SimulatorError(f'non-JSON reply to {line.split()[0]}: {reply[:80]!r}') from error
            if not isinstance(state, dict):
                raise SimulatorError('replies must be JSON objects')
            if 'error' in state:
                raise SimulatorError(str(state['error']))
            return state

    def close(self, timeout: float = 5.0) -> None:
        if self.alive():
            try:
                with self.turn():
                    self.process.stdin.write('QUIT\n')
                    self.process.stdin.flush()
                self.process.wait(timeout=timeout)
            except (OSError, subprocess.TimeoutExpired):
                self.process.terminate()
                self.process.wait(timeout=timeout)
        for stream in (self.process.stdin, self.process.stdout):
            with contextlib.suppress(OSError):
                stream.close()
        if self.log is not subprocess.DEVNULL:
            self.log.close()


class Runner:
    """Keeps a simulator running between browser polls.

    ``run_command(units)`` builds the command that advances the machine by
    ``units`` of the system's own measure (clock steps, instructions or video
    frames); ``progress`` names the state field that counts them. Batches are
    sized to take about ``batch_seconds``, so a control request waits at most
    about one batch. With ``real_rate`` (units per second of the real
    machine) the runner sleeps instead of running ahead of real time.

    ``drains`` name reply fields that the simulator empties on every reply,
    such as console output. The runner concatenates them across batches and
    hands them to the next snapshot exactly once. ``collect(sim, state)`` may
    add fields after each batch with further commands (a framebuffer, say).
    """

    def __init__(self, sim: Simulator, run_command: Callable[[int], str], *, progress: str,
                 real_rate: float | None = None, batch_seconds: float = 0.02,
                 min_batch: int = 1, max_batch: int = 100_000_000, drains: Iterable[str] = (),
                 collect: Callable[[Simulator, dict], None] | None = None,
                 idle_command: str = 'STATE'):
        self.sim, self.run_command, self.progress = sim, run_command, progress
        self.real_rate, self.batch_seconds = real_rate, batch_seconds
        self.min_batch, self.max_batch = min_batch, max_batch
        self.drains, self.collect, self.idle_command = tuple(drains), collect, idle_command
        self.units = min_batch
        self.cost = None            # seconds per unit, smoothed
        self.latest: dict = {}
        self.pending: dict = {}
        self._empty: dict = {}      # an empty value of each drain's type
        self.error: str | None = None
        self._state_lock = threading.Lock()
        self._running = threading.Event()
        self._closed = threading.Event()
        self._origin = (0.0, 0)     # (wall time, progress) when pacing restarted
        self._thread = threading.Thread(target=self._loop, name='sim-runner', daemon=True)

    def start(self) -> 'Runner':
        self._thread.start()
        return self

    @property
    def running(self) -> bool:
        return self._running.is_set()

    def set_running(self, running: bool) -> None:
        if running and not self.running:
            self.error = None
            self._origin = (time.perf_counter(), self.latest.get(self.progress, 0))
            self._running.set()
        elif not running:
            self._running.clear()

    def record(self, state: dict) -> None:
        """Merge a reply: keep it as the latest state and queue its drains."""
        with self._state_lock:
            state = dict(state)
            for key in self.drains:
                if key in state:
                    value = state.pop(key)
                    self._empty[key] = value[:0]
                    self.pending[key] = self.pending[key] + value if key in self.pending else value
            self.latest = state

    def snapshot(self) -> dict:
        """The latest state with every drain accumulated since the last snapshot."""
        if not self.running:
            state = self.sim.command(self.idle_command)
            if self.collect:
                self.collect(self.sim, state)
            self.record(state)
        with self._state_lock:
            state = {**self.latest, **self._empty, **self.pending, 'running': self.running}
            if self.error:
                state['runnerError'] = self.error
            self.pending = {}
            return state

    def act(self, lines: str | Iterable[str]) -> dict:
        """Run control command(s) between batches and return a snapshot."""
        lines = [lines] if isinstance(lines, str) else list(lines)
        with self.sim.turn():
            for line in lines:
                state = self.sim.command(line)
                if self.collect:
                    self.collect(self.sim, state)
                self.record(state)
        if self.running:      # control work does not count as running behind real time
            self._origin = (time.perf_counter(), self.latest.get(self.progress, 0))
        return self.snapshot()

    def close(self) -> None:
        self._closed.set()
        self._running.set()
        if self._thread.is_alive():
            self._thread.join(timeout=10)

    def _ahead(self) -> float:
        """Seconds the emulation is ahead of real time (negative when behind)."""
        start, done = self._origin
        now = time.perf_counter()
        ahead = (self.latest.get(self.progress, done) - done) / self.real_rate - (now - start)
        if ahead < -0.25:     # cannot keep up: do not try to catch up in a burst later
            self._origin = (now, self.latest.get(self.progress, done))
            return 0.0
        return ahead

    def _loop(self) -> None:
        while not self._closed.is_set():
            if not self._running.wait(timeout=0.1) or self._closed.is_set():
                continue
            if self.sim.waiting:
                time.sleep(0.0005)       # a control request is queued: let it in
                continue
            if self.real_rate:
                ahead = self._ahead()
                if ahead > 0:
                    time.sleep(min(ahead, 0.05))
                    continue
            units = self.units
            if self.real_rate:
                units = min(units, max(self.min_batch, int(self.real_rate * self.batch_seconds)))
            start = time.perf_counter()
            try:
                with self.sim.turn():
                    state = self.sim.command(self.run_command(units))
                    if self.collect:
                        self.collect(self.sim, state)
            except (SimulatorError, OSError, ValueError) as error:
                self.error = str(error)
                self._running.clear()
                continue
            spent = max(time.perf_counter() - start, 1e-6)
            self.record(state)
            per_unit = spent / units
            self.cost = per_unit if self.cost is None else 0.7 * self.cost + 0.3 * per_unit
            self.units = max(self.min_batch, min(self.max_batch, int(self.batch_seconds / self.cost)))


Route = Callable[[bytes | None, Mapping[str, str]], tuple]


def make_server(*, web_root: Path, runner: Runner, control: Callable[[dict], object],
                port: int, bind: str = '0.0.0.0', waveform: Path | None = None,
                get_routes: Mapping[str, Route] | None = None,
                post_routes: Mapping[str, tuple[Route, int]] | None = None) -> ThreadingHTTPServer:
    """Build the standard panel server (HOST.md, "HTTP API").

    ``control(body)`` validates a ``POST /api/control`` object and returns one
    command line, a list of them, or a ready reply dict; it raises ValueError
    for a bad request. The standard actions ``RUN`` (``value`` true/false) and
    ``STATE`` are handled here. ``get_routes``/``post_routes`` map extra paths
    to ``handler(body, query) -> (status, payload[, content_type])``; a POST
    route also names its byte limit.
    """
    get_routes = dict(get_routes or {})
    post_routes = dict(post_routes or {})
    sim = runner.sim

    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(web_root), **kwargs)

        def log_message(self, *args):
            pass

        def end_headers(self):
            self.send_header('Cache-Control', 'no-store')
            super().end_headers()

        def translate_path(self, path):
            name = unquote(urlsplit(path).path)
            if name.startswith('/surfer/'):
                candidate = (SURFER_ROOT / name[len('/surfer/'):]).resolve()
                if not candidate.is_relative_to(SURFER_ROOT.resolve()):
                    return str(SURFER_ROOT / 'not-found')
                return str(candidate)
            return super().translate_path(path)

        def reply(self, status, payload, kind='application/json', headers=None, head=False):
            data = json.dumps(payload).encode() if kind == 'application/json' else payload
            self.send_response(status)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(data)))
            for key, value in (headers or {}).items():
                self.send_header(key, str(value))
            self.end_headers()
            if not head:
                self.wfile.write(data)

        def route_reply(self, result, head=False):
            status, payload, *kind = result
            self.reply(status, payload, kind[0] if kind else 'application/json', head=head)

        def query(self):
            pairs = (item.partition('=') for item in urlsplit(self.path).query.split('&') if item)
            return {unquote(k): unquote(v) for k, _, v in pairs}

        def serve_waveform(self, head=False):
            if waveform is None:
                return self.reply(404, {'error': 'this system has no waveform capture'}, head=head)
            with sim.turn():
                version = runner.latest.get('captureVersion', 0)
                data = waveform.read_bytes() if version and waveform.exists() else None
            if data is None:
                return self.reply(404, {'error': 'Capture a waveform first'}, head=head)
            self.reply(200, data, 'application/octet-stream', {'X-Waveform-Version': version}, head)

        def guarded(self, action):
            try:
                action()
            except ValueError as error:
                self.reply(400, {'error': str(error)})
            except (SimulatorError, OSError) as error:
                self.reply(500, {'error': str(error)})

        def do_HEAD(self):
            if urlsplit(self.path).path == '/waveform.fst':
                return self.guarded(lambda: self.serve_waveform(head=True))
            super().do_HEAD()

        def do_GET(self):
            path = urlsplit(self.path).path
            if path == '/api/state':
                return self.guarded(lambda: self.reply(200, runner.snapshot()))
            if path == '/api/health':
                return self.reply(200, {'ok': sim.alive(), 'running': runner.running,
                                        'error': runner.error})
            if path == '/waveform.fst':
                return self.guarded(self.serve_waveform)
            if path in get_routes:
                return self.guarded(lambda: self.route_reply(get_routes[path](None, self.query())))
            if path.startswith('/api/'):
                return self.reply(404, {'error': 'unknown endpoint'})
            super().do_GET()

        def do_POST(self):
            # Same-origin only: another site open in the browser must not drive the machine.
            origin = self.headers.get('Origin')
            if origin is not None and origin != f'http://{self.headers.get("Host")}':
                return self.reply(403, {'error': 'cross-origin request refused'})
            path = urlsplit(self.path).path
            if path == '/api/control':
                limit = MAX_CONTROL_BYTES
            elif path in post_routes:
                limit = post_routes[path][1]
            else:
                return self.reply(404, {'error': 'unknown endpoint'})
            try:
                length = int(self.headers.get('Content-Length', '0'))
            except ValueError:
                length = -1
            if not 0 < length <= limit:
                return self.reply(413 if length > limit else 400,
                                  {'error': f'request body must be 1..{limit} bytes'})
            body = self.rfile.read(length)
            if path in post_routes:
                return self.guarded(lambda: self.route_reply(post_routes[path][0](body, self.query())))
            self.guarded(lambda: self.reply(200, handle_control(body)))

    def handle_control(raw: bytes) -> dict:
        try:
            body = json.loads(raw)
        except json.JSONDecodeError as error:
            raise ValueError('body must be JSON') from error
        return apply_control(runner, control, body)

    return ThreadingHTTPServer((bind, port), Handler)


def apply_control(runner: Runner, control: Callable[[dict], object], body: object) -> dict:
    """Validate and perform one control object; HTTP and terminal front ends share it.

    Handles the standard actions RUN and STATE, then the system's own
    ``control(body)``. Raises ValueError for an invalid request.
    """
    if not isinstance(body, dict) or not isinstance(body.get('action'), str):
        raise ValueError('expected {"action": ...}')
    if body['action'] == 'RUN':
        if not isinstance(body.get('value'), bool):
            raise ValueError('RUN needs "value": true or false')
        runner.set_running(body['value'])
        return runner.snapshot()
    if body['action'] == 'STATE':
        return runner.snapshot()
    result = control(body)
    if isinstance(result, dict):
        return result
    if result is None:
        raise ValueError(f'invalid control action {body["action"]!r}')
    return runner.act(result)


def int_field(body: Mapping, key: str, low: int, high: int, default: int | None = None) -> int:
    """Read a bounded integer from a control body (bools are refused)."""
    value = body.get(key, default)
    if type(value) is not int or not low <= value <= high:
        raise ValueError(f'{key} must be an integer {low}..{high}')
    return value


def port_from_env(variable: str, default: int) -> int:
    value = int(os.environ.get(variable, default))
    if not 0 < value < 65536:
        raise SystemExit(f'{variable} must be a TCP port')
    return value


def serve_forever(server: ThreadingHTTPServer, runner: Runner, title: str) -> None:
    """Print the URL, serve until interrupted, then stop the runner and simulator."""
    host, port = server.server_address[:2]
    print(f'{title}: http://localhost:{port}/', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        runner.close()
        runner.sim.close()
