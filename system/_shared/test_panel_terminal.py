#!/usr/bin/env python3
"""Tests for the terminal front ends: panel_client.py, panel_cli.py, panel_tui.py.

    python3 system/_shared/test_panel_terminal.py

Drives the system template's host/server.py against stub_simulator.py, by
HTTP and in-process (--direct). The curses session test needs a POSIX pty
and is skipped elsewhere.
"""
from __future__ import annotations

import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from panel_client import (HttpPanel, PanelError, console_text, open_panel,  # noqa: E402
                          text_to_keys)
from panel_tui import Model, Worker, feed_console, handle_key, render  # noqa: E402

CLI = HERE / 'panel_cli.py'
TEMPLATE_SERVER = HERE.parent / '_template/host/server.py'
STUB = f'"{sys.executable}" "{HERE / "stub_simulator.py"}"'
ENV = {**os.environ, 'PANEL_SIMULATOR': STUB, 'PYTHONIOENCODING': 'utf-8'}


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


def cli(*args, stdin=None, timeout=60):
    return subprocess.run([sys.executable, str(CLI), *args], input=stdin, env=ENV,
                          capture_output=True, text=True, encoding="utf-8", timeout=timeout)


class TemplateServer:
    def __enter__(self):
        self.port = free_port()
        self.url = f'http://127.0.0.1:{self.port}'
        self.proc = subprocess.Popen([sys.executable, str(TEMPLATE_SERVER), '--port', str(self.port),
                                      '--bind', '127.0.0.1'], env=ENV,
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        panel = HttpPanel(self.url, timeout=2)
        for _ in range(200):
            try:
                panel.health()
                return self
            except PanelError:
                time.sleep(0.05)
        raise RuntimeError('template server did not start')

    def __exit__(self, *exc):
        self.proc.terminate()
        self.proc.wait(timeout=10)


class ClientTest(unittest.TestCase):
    def test_text_and_console_helpers(self):
        self.assertEqual(text_to_keys('A\nB\r\nC'), [65, 13, 66, 13, 67])
        self.assertEqual(console_text({'tx': [72, 105]}), 'Hi')
        self.assertEqual(console_text({'tx': 'Hi'}), 'Hi')
        self.assertEqual(console_text({}), '')
        self.assertEqual(console_text({'tx': [ord('O'), ord('K') | 0x80]}, seven_bit=True), 'OK')
        self.assertEqual(console_text({'tx': 'O\xcb'}, seven_bit=True), 'OK')

    def test_direct_panel(self):
        os.environ['PANEL_SIMULATOR'] = STUB
        try:
            panel = open_panel('_template', direct=True)
        finally:
            del os.environ['PANEL_SIMULATOR']
        try:
            self.assertEqual(panel.type_text('x' * 300)['tx'][-1], ord('x'))   # 3 KEY requests
            panel.run(True)
            time.sleep(0.2)
            self.assertGreater(panel.state()['cycles'], 0)
            self.assertIsNone(panel.waveform())
            panel.control({'action': 'CAPTURE', 'cycles': 32})
            self.assertEqual(panel.waveform()[0][:7], b'STUBFST')
            with self.assertRaisesRegex(PanelError, 'invalid control'):
                panel.control({'action': 'NOPE'})
            self.assertEqual(panel.panel_lines({'cycles': 1234})[0].split(), ['cycles', '1,234'])
        finally:
            panel.close()

    def test_unreachable_server(self):
        with self.assertRaisesRegex(PanelError, 'cannot reach'):
            HttpPanel(f'http://127.0.0.1:{free_port()}', timeout=2).state()

    def test_direct_requires_system(self):
        with self.assertRaisesRegex(PanelError, '--system'):
            open_panel(direct=True)
        with self.assertRaisesRegex(PanelError, 'no host/server.py'):
            open_panel('no_such_system')


class CliTest(unittest.TestCase):
    def test_direct_json_status(self):
        result = cli('--system', '_template', '--direct', '--json', 'status')
        self.assertEqual(result.returncode, 0, result.stderr)
        state = json.loads(result.stdout)
        self.assertEqual((state['cycles'], state['running']), (0, False))

    def test_direct_repl_script(self):
        with tempfile.TemporaryDirectory() as tmp:
            fst = Path(tmp) / 'cap.fst'
            script = (f'# comment\ntype "HELLO" --cr\nrun\nwait --until 200000 --timeout 20\n'
                      f'stop\ncapture --cycles 64 -o "{fst.as_posix()}"\nstatus\nquit\n')
            result = cli('--system', '_template', '--direct', 'repl', stdin=script)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('HELLO', result.stdout)
            self.assertIn('[stopped]', result.stdout)
            self.assertIn('file=', result.stdout)
            self.assertEqual(fst.read_bytes()[:7], b'STUBFST')

    def test_seven_bit_console(self):
        raw = cli('--system', '_template', '--direct', 'repl', stdin='type "O\u00cb"\n')
        masked = cli('--system', '_template', '--direct', '--7bit', 'repl', stdin='type "O\u00cb"\n')
        self.assertIn('O\u00cb', raw.stdout)
        self.assertIn('OK', masked.stdout)

    def test_repl_reports_failures(self):
        result = cli('--system', '_template', '--direct', 'repl',
                     stdin='control {"action": "NOPE"}\nbogus\nstatus\n')
        self.assertEqual(result.returncode, 1)
        self.assertIn("invalid control action 'NOPE'", result.stderr)
        self.assertIn('[stopped]', result.stdout)        # later commands still ran

    def test_http_commands(self):
        with TemplateServer() as server:
            base = ('--system', '_template', '--url', server.url)
            self.assertEqual(cli(*base, 'run').returncode, 0)
            result = cli(*base, 'type', 'READY')
            self.assertIn('READY', result.stdout)        # the stub echoes keys at once
            cli(*base, 'type', 'OK')
            # The echo was already delivered to the type command; wait sees only new output.
            waited = cli(*base, '--json', 'wait', '--until', '1', '--timeout', '10')
            self.assertEqual(waited.returncode, 0, waited.stderr)
            self.assertTrue(json.loads(waited.stdout)['matched'])
            timeout = cli(*base, 'wait', '--for', 'NEVER', '--timeout', '0.5')
            self.assertEqual(timeout.returncode, 1)
            self.assertIn('timed out', timeout.stderr)
            bad = cli(*base, 'control', '{"action": "KEY", "keys": [999]}')
            self.assertEqual(bad.returncode, 1)
            self.assertIn('400', bad.stderr)
            capture = cli(*base, '--json', 'capture', '--cycles', '16')
            self.assertGreaterEqual(json.loads(capture.stdout)['captureVersion'], 1)
            health = json.loads(cli(*base, '--json', 'health').stdout)
            self.assertTrue(health['ok'] and health['running'])

    def test_usage_errors(self):
        self.assertEqual(cli().returncode, 2)
        self.assertEqual(cli('--direct', 'status').returncode, 2)
        down = cli('--url', f'http://127.0.0.1:{free_port()}', '--timeout', '2', 'status')
        self.assertEqual(down.returncode, 1)
        self.assertIn('cannot reach', down.stderr)


class TuiLogicTest(unittest.TestCase):
    def test_feed_console(self):
        model = Model('t', 'w')
        feed_console(model, 'one\r\ntwo\rthr')
        feed_console(model, 'ex\be\n\x00')
        self.assertEqual(model.console, ['one', 'two', 'three'])
        self.assertEqual(model.partial, '')

    def test_keys(self):
        model = Model('t', 'w', state={'running': False})
        self.assertEqual(handle_key(model, 'r'), ('run', True))
        self.assertIsNone(handle_key(model, 'i'))
        for key in 'LIST':
            handle_key(model, key)
        handle_key(model, 'BACKSPACE')
        self.assertEqual(handle_key(model, 'ENTER'), ('type', 'LIS\r'))
        self.assertEqual(model.mode, 'type')               # stays in type mode like a terminal
        handle_key(model, 'ESC')
        handle_key(model, ':')
        for key in 'run':
            handle_key(model, key)
        self.assertEqual(handle_key(model, 'ENTER'), ('command', 'run'))
        self.assertEqual(model.mode, 'normal')
        self.assertEqual(handle_key(model, 'c'), ('command', 'capture --cycles 4096'))
        handle_key(model, 'q')
        self.assertTrue(model.quit)

    def test_render_fits_screen(self):
        model = Model('Altair', 'http://x', connected=True, state={'running': True})
        feed_console(model, ''.join(f'line {i}\n' for i in range(100)))
        rows = render(model, ['cycles 5'], 40, 12)
        self.assertEqual(len(rows), 12)
        self.assertTrue(all(len(text) == 39 for text, _ in rows))
        self.assertIn('[RUN]', rows[0][0])
        self.assertIn('line 99', ''.join(text for text, _ in rows))
        model.show_help = True
        self.assertIn('run / stop', ''.join(text for text, _ in render(model, [], 80, 24)))
        model.connected = False
        self.assertIn('[OFFLINE]', render(model, [], 80, 24)[0][0])

    def test_worker_actions(self):
        os.environ['PANEL_SIMULATOR'] = STUB
        try:
            panel = open_panel('_template', direct=True)
        finally:
            del os.environ['PANEL_SIMULATOR']
        model = Model(panel.title, panel.where())
        worker = Worker(panel, model)
        try:
            worker.perform(('type', 'HI\r'))
            worker.perform(('command', 'control {"action": "KEY", "keys": [33]}'))
            worker.perform(('command', '{"action": "KEY", "keys": [63]}'))
            worker.perform(('command', 'capture --cycles 8'))
            self.assertEqual(model.console, ['HI'])
            self.assertEqual(model.partial, '!?')
            self.assertIn('captured 8 cycles', model.message)
            with self.assertRaises(PanelError):
                worker.perform(('command', 'tui'))
        finally:
            panel.close()


@unittest.skipUnless(sys.platform != 'win32', 'needs a POSIX pty')
class TuiSessionTest(unittest.TestCase):
    def test_curses_session(self):
        import pty
        import select
        pid, fd = pty.fork()
        if pid == 0:
            os.environ.update(ENV, TERM='xterm', LINES='24', COLUMNS='80')
            os.execv(sys.executable, [sys.executable, str(CLI), '--system', '_template', '--direct', 'tui'])
        screen = b''

        def read_for(seconds):
            nonlocal screen
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                ready, _, _ = select.select([fd], [], [], 0.05)
                if ready:
                    try:
                        screen += os.read(fd, 65536)
                    except OSError:
                        return

        read_for(1.5)
        for keys in (b'r', b'i', b'HELLO\r', b'\x1b', b'q'):
            os.write(fd, keys)
            read_for(0.6)
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        self.assertEqual(os.waitstatus_to_exitcode(status), 0, screen[-500:])
        self.assertIn(b'[SYSTEM_NAME] front panel', screen)
        self.assertIn(b'RUN]', screen)          # curses redraws only the changed cells
        self.assertIn(b'HELLO', screen)


if __name__ == '__main__':
    unittest.main(verbosity=2)
