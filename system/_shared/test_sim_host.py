#!/usr/bin/env python3
"""Tests for sim_host.py and the system template's host/server.py.

    python3 system/_shared/test_sim_host.py

Uses stub_simulator.py, so no RTL build is needed.
"""
from __future__ import annotations

import http.client
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from sim_host import Runner, Simulator, SimulatorError, int_field, make_server  # noqa: E402

STUB = [sys.executable, str(HERE / 'stub_simulator.py')]
TEMPLATE_SERVER = HERE.parent / '_template/host/server.py'


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


def call(port, method, path, body=None, headers=None):
    connection = http.client.HTTPConnection('127.0.0.1', port, timeout=10)
    data = body if isinstance(body, bytes) or body is None else json.dumps(body).encode()
    connection.request(method, path, body=data, headers={'Content-Type': 'application/json', **(headers or {})})
    response = connection.getresponse()
    payload = response.read()
    connection.close()
    kind = response.getheader('Content-Type', '')
    return response.status, (json.loads(payload) if 'json' in kind and payload else payload), response


class ProtocolTest(unittest.TestCase):
    def setUp(self):
        self.sim = Simulator(STUB)

    def tearDown(self):
        self.sim.close()

    def test_round_trip_and_error(self):
        self.assertEqual(self.sim.command('RUN 10')['cycles'], 10)
        with self.assertRaisesRegex(SimulatorError, 'unknown command'):
            self.sim.command('BOGUS')
        self.assertEqual(self.sim.command('STATE')['cycles'], 10)   # still in step after an error

    def test_one_line_per_command(self):
        with self.assertRaises(ValueError):
            self.sim.command('STATE\nRUN 5')

    def test_concurrent_callers_never_interleave(self):
        errors = []

        def worker():
            try:
                for _ in range(200):
                    before = self.sim.command('STATE')['cycles']
                    self.assertGreaterEqual(self.sim.command('RUN 1')['cycles'], before + 1)
            except Exception as error:  # noqa: BLE001
                errors.append(error)
        threads = [threading.Thread(target=worker) for _ in range(4)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        self.assertEqual(errors, [])
        self.assertEqual(self.sim.command('STATE')['cycles'], 800)


class RunnerTest(unittest.TestCase):
    def make(self, **kwargs):
        self.sim = Simulator(STUB, env={'STUB_NS_PER_CYCLE': '20'})
        self.runner = Runner(self.sim, lambda n: f'RUN {n}', progress='cycles', drains=('tx',), **kwargs)
        self.runner.start()
        self.addCleanup(self.sim.close)
        self.addCleanup(self.runner.close)

    def test_runs_without_polling(self):
        self.make()
        self.runner.set_running(True)
        time.sleep(0.5)
        self.assertGreater(self.runner.snapshot()['cycles'], 1_000_000)

    def test_paced_to_real_rate(self):
        self.make(real_rate=1_000_000)
        self.runner.set_running(True)
        time.sleep(0.2)
        start, begin = time.perf_counter(), self.runner.snapshot()['cycles']
        time.sleep(1.5)
        rate = (self.runner.snapshot()['cycles'] - begin) / (time.perf_counter() - start)
        self.assertAlmostEqual(rate / 1_000_000, 1.0, delta=0.1)

    def test_drain_bytes_not_lost_or_repeated_across_snapshots(self):
        self.make()
        self.runner.set_running(True)
        seen = []
        for byte in range(65, 91):
            seen += self.runner.act(f'KEY {byte}')['tx']
            seen += self.runner.snapshot()['tx']
        self.assertEqual(seen, list(range(65, 91)))

    def test_control_latency_while_running(self):
        self.make(batch_seconds=0.02)
        self.runner.set_running(True)
        time.sleep(0.3)
        worst = 0.0
        for _ in range(20):
            start = time.perf_counter()
            self.runner.act('STATE')
            worst = max(worst, time.perf_counter() - start)
        self.assertLess(worst, 0.1)

    def test_simulator_error_stops_runner(self):
        self.sim = Simulator(STUB)
        self.runner = Runner(self.sim, lambda n: 'BOGUS', progress='cycles').start()
        self.addCleanup(self.sim.close)
        self.addCleanup(self.runner.close)
        self.runner.set_running(True)
        time.sleep(0.2)
        self.assertFalse(self.runner.running)
        self.assertIn('unknown command', self.runner.snapshot()['runnerError'])


class HttpTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        web = Path(self.tmp.name) / 'web'
        web.mkdir()
        (web / 'index.html').write_text('<!DOCTYPE html><title>panel</title>')
        self.wave = Path(self.tmp.name) / 'wave.fst'
        self.sim = Simulator(STUB, env={'FST_PATH': str(self.wave)})
        self.runner = Runner(self.sim, lambda n: f'RUN {n}', progress='cycles', drains=('tx',)).start()

        def control(body):
            if body['action'] == 'KEY':
                return f'KEY {int_field(body, "key", 0, 255)}'
            if body['action'] == 'CAPTURE':
                return f'CAPTURE {int_field(body, "cycles", 1, 65536)}'
            return None
        self.port = free_port()
        echo = (lambda body, query: (200, {'bytes': len(body), 'query': dict(query)}), 16)
        self.server = make_server(web_root=web, runner=self.runner, control=control, port=self.port,
                                  bind='127.0.0.1', waveform=self.wave,
                                  get_routes={'/api/hello': lambda body, query: (200, b'hi', 'text/plain')},
                                  post_routes={'/api/echo': echo})
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.runner.close()
        self.sim.close()
        self.tmp.cleanup()

    def test_static_health_and_state(self):
        status, body, _ = call(self.port, 'GET', '/')
        self.assertEqual((status, b'panel' in body), (200, True))
        self.assertEqual(call(self.port, 'GET', '/api/health')[1]['ok'], True)
        status, state, response = call(self.port, 'GET', '/api/state')
        self.assertEqual((status, state['running'], state['tx']), (200, False, []))
        self.assertEqual(response.getheader('Cache-Control'), 'no-store')

    def test_run_and_stop(self):
        self.assertTrue(call(self.port, 'POST', '/api/control', {'action': 'RUN', 'value': True})[1]['running'])
        time.sleep(0.2)
        self.assertGreater(call(self.port, 'GET', '/api/state')[1]['cycles'], 0)
        self.assertFalse(call(self.port, 'POST', '/api/control', {'action': 'RUN', 'value': False})[1]['running'])

    def test_control_validation(self):
        bad = [({'action': 'KEY', 'key': 300}, 400), ({'action': 'KEY', 'key': True}, 400),
               ({'action': 'NOPE'}, 400), ({'action': 'RUN'}, 400), (['KEY'], 400)]
        for body, status in bad:
            self.assertEqual(call(self.port, 'POST', '/api/control', body)[0], status, body)
        self.assertEqual(call(self.port, 'POST', '/api/control', b'x' * 5000)[0], 413)
        self.assertEqual(call(self.port, 'POST', '/api/control', b'{bad')[0], 400)
        self.assertEqual(call(self.port, 'POST', '/api/control', {'action': 'KEY', 'key': 72})[1]['tx'], [72])

    def test_cross_origin_refused(self):
        status, _, _ = call(self.port, 'POST', '/api/control', {'action': 'STATE'},
                            {'Origin': 'http://evil.example'})
        self.assertEqual(status, 403)
        same = {'Origin': f'http://127.0.0.1:{self.port}'}
        self.assertEqual(call(self.port, 'POST', '/api/control', {'action': 'STATE'}, same)[0], 200)

    def test_waveform_capture(self):
        self.assertEqual(call(self.port, 'GET', '/waveform.fst')[0], 404)
        state = call(self.port, 'POST', '/api/control', {'action': 'CAPTURE', 'cycles': 100})[1]
        status, data, response = call(self.port, 'GET', f'/waveform.fst?capture={state["captureVersion"]}')
        self.assertEqual((status, data[:7]), (200, b'STUBFST'))
        self.assertEqual(response.getheader('X-Waveform-Version'), '1')
        self.assertEqual(call(self.port, 'HEAD', '/waveform.fst')[0], 200)

    def test_extra_routes_and_unknown(self):
        self.assertEqual(call(self.port, 'GET', '/api/hello')[1], b'hi')
        self.assertEqual(call(self.port, 'POST', '/api/echo?x=1', b'abc')[1], {'bytes': 3, 'query': {'x': '1'}})
        self.assertEqual(call(self.port, 'POST', '/api/echo', b'a' * 17)[0], 413)
        self.assertEqual(call(self.port, 'GET', '/api/missing')[0], 404)
        self.assertEqual(call(self.port, 'POST', '/api/missing', b'{}')[0], 404)

    def test_surfer_path_cannot_escape(self):
        self.assertEqual(call(self.port, 'GET', '/surfer/../../etc/passwd')[0], 404)


class TemplateServerTest(unittest.TestCase):
    def test_template_runs_against_stub(self):
        port = free_port()
        env = {**os.environ, 'PANEL_SIMULATOR': f'"{sys.executable}" "{HERE / "stub_simulator.py"}"'}
        server = subprocess.Popen([sys.executable, str(TEMPLATE_SERVER), '--port', str(port), '--bind', '127.0.0.1'],
                                  env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for _ in range(100):
                try:
                    call(port, 'GET', '/api/health')
                    break
                except OSError:
                    time.sleep(0.05)
            status, page, _ = call(port, 'GET', '/')
            self.assertEqual(status, 200)
            self.assertIn(b'app.js', page)
            self.assertEqual(call(port, 'GET', '/app.js')[0], 200)
            state = call(port, 'POST', '/api/control', {'action': 'KEY', 'keys': [79, 75]})[1]
            self.assertEqual(state['tx'], [79, 75])
            self.assertEqual(call(port, 'POST', '/api/control', {'action': 'KEY', 'keys': [256]})[0], 400)
            self.assertEqual(call(port, 'POST', '/api/control', {'action': 'RESET'})[0], 500)  # stub lacks RESET
            call(port, 'POST', '/api/control', {'action': 'RUN', 'value': True})
            time.sleep(0.3)
            self.assertGreater(call(port, 'GET', '/api/state')[1]['cycles'], 0)
            version = call(port, 'POST', '/api/control', {'action': 'CAPTURE', 'cycles': 64})[1]['captureVersion']
            self.assertEqual(call(port, 'GET', f'/waveform.fst?capture={version}')[0], 200)
        finally:
            server.terminate()
            server.wait(timeout=10)


if __name__ == '__main__':
    unittest.main(verbosity=2)
