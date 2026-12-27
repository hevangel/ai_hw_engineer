#!/usr/bin/env python3
"""Unit tests for Micral N panel_client, panel_cli, and panel_tui against a mock HTTP server."""

from __future__ import annotations

import json
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlsplit

SYSTEM_DIR = Path(__file__).resolve().parents[1]
HOST_DIR = SYSTEM_DIR / "host"
if str(HOST_DIR) not in sys.path:
    sys.path.insert(0, str(HOST_DIR))

import panel_cli  # noqa: E402
import panel_client  # noqa: E402
import panel_tui  # noqa: E402


class MockMicralState:
    def __init__(self) -> None:
        self.pc = 0x000D
        self.a = 0x42
        self.flags = 0b0101
        self.running = False
        self.halted = False
        self.substitution = False
        self.switch_data = 0
        self.panel_input = 0x80
        self.trap_enabled = False
        self.trap_address = 0x0040
        self.cycles = 100
        self.instructions = 25
        self.capture_version = 0
        self.capture_cycles = 0
        self.tty_log = "8d0aa04d3aa0"
        self.tty_sent: list[str] = []
        self.mem = [0x00] * 16384
        self.mem[0x1000] = 0x11

    def as_json(self) -> dict[str, Any]:
        base = self.pc & 0x3FF0
        return {
            "pc": self.pc,
            "a": self.a,
            "flags": self.flags,
            "halted": self.halted,
            "running": self.running,
            "trapEnabled": self.trap_enabled,
            "trapAddress": self.trap_address,
            "substitution": self.substitution,
            "switchData": self.switch_data,
            "panelInput": self.panel_input,
            "address": self.pc,
            "data": self.mem[self.pc],
            "memoryRead": True,
            "memoryWrite": False,
            "ioRead": False,
            "ioWrite": False,
            "lastOutputPort": 23,
            "lastOutputData": 0x0A,
            "cycles": self.cycles,
            "instructions": self.instructions,
            "pendingTty": 0,
            "captureVersion": self.capture_version,
            "captureCycles": self.capture_cycles,
            "captureStartCycle": 0,
            "memoryBase": base,
            "tty": self.tty_log,
            "memory": self.mem[base : base + 16],
            "ram": self.mem[0x1000 : 0x1010],
            "outputs": [0] * 15 + [0x0A] + [0] * 8,
        }


def make_handler(sim: MockMicralState) -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def send_json(self, obj: dict[str, Any], code: int = 200) -> None:
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            parsed = urlsplit(self.path)
            if parsed.path == "/api/state":
                if sim.running:
                    sim.cycles += 1200
                self.send_json(sim.as_json())
            elif parsed.path == "/api/health":
                self.send_json({"ok": True, "surfer": True, "image": "mock.hex"})
            elif parsed.path == "/api/memory":
                q = parse_qs(parsed.query)
                addr = int(q.get("addr", ["0"])[0])
                length = int(q.get("len", ["16"])[0])
                self.send_json({"address": addr, "bytes": sim.mem[addr : addr + length]})
            else:
                self.send_json({"error": "not found"}, 404)

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length) or b"{}")
            if self.path == "/api/tty":
                sim.tty_sent.append(body["text"])
                self.send_json(sim.as_json())
                return
            if self.path != "/api/control":
                self.send_json({"error": "not found"}, 404)
                return
            action = body["action"]
            if action == "AUTO":
                sim.running = True
            elif action == "PAUSE":
                sim.running = False
            elif action == "RESET":
                sim.running = False
                sim.pc = 0
                sim.cycles = 0
                sim.instructions = 0
            elif action == "STEP":
                sim.instructions += 1
                sim.cycles += 2
                sim.pc = (sim.pc + 1) & 0x3FFF
            elif action == "CYCLE":
                sim.cycles += 1
            elif action == "BURST":
                sim.cycles += int(body.get("cycles", 1200))
            elif action == "INPUT":
                sim.panel_input = int(body["value"])
            elif action == "SUB":
                sim.substitution = bool(body["enabled"])
                sim.switch_data = int(body["value"])
            elif action == "TRAP":
                sim.trap_enabled = bool(body["enabled"])
                sim.trap_address = int(body["address"])
            elif action == "POKE":
                sim.mem[int(body["address"])] = int(body["value"])
            elif action == "CAPTURE":
                sim.capture_version += 1
                sim.capture_cycles = int(body["cycles"])
            self.send_json(sim.as_json())

    return Handler


class DummyWorker:
    def __init__(self) -> None:
        self.events: list[tuple[str, Any]] = []

    def enqueue(self, kind: str, payload: Any = None) -> None:
        self.events.append((kind, payload))


class MicralCliTuiTests(unittest.TestCase):
    server: HTTPServer
    thread: threading.Thread
    sim: MockMicralState
    url: str

    @classmethod
    def setUpClass(cls) -> None:
        cls.sim = MockMicralState()
        cls.server = HTTPServer(("127.0.0.1", 0), make_handler(cls.sim))
        cls.url = f"http://127.0.0.1:{cls.server.server_port}"
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self) -> None:
        self.sim.tty_sent.clear()
        self.sim.running = False

    def test_helpers_and_loopback_guard(self) -> None:
        self.assertEqual(panel_client.parse_hex("0x3b"), 0x3B)
        self.assertEqual(panel_client.parse_hex("$3FFF"), 0x3FFF)
        with self.assertRaises(ValueError):
            panel_client.parse_hex("4000", 0x3FFF)
        with self.assertRaises(ValueError):
            panel_client.MicralClient("http://example.com:8080")
        self.assertEqual(panel_client.decode_tty("8d0aa04d3aa0"), "\n M: ")
        self.assertEqual(panel_client.format_flags(0b1010), "C.S.")
        self.assertEqual(panel_client.format_bits(0x81, 8, split_at=4), "*...|...*")

    def test_cli_subcommands(self) -> None:
        self.assertEqual(panel_cli.main(["--url", self.url, "input", "80"]), 0)
        self.assertEqual(self.sim.panel_input, 0x80)

        self.assertEqual(panel_cli.main(["--url", self.url, "sub", "on", "44"]), 0)
        self.assertTrue(self.sim.substitution)
        self.assertEqual(self.sim.switch_data, 0x44)

        self.assertEqual(panel_cli.main(["--url", self.url, "trap", "on", "0040"]), 0)
        self.assertTrue(self.sim.trap_enabled)
        self.assertEqual(self.sim.trap_address, 0x0040)

        self.assertEqual(panel_cli.main(["--url", self.url, "poke", "1000", "5A"]), 0)
        self.assertEqual(self.sim.mem[0x1000], 0x5A)

        self.assertEqual(panel_cli.main(["--url", self.url, "mem", "1000", "4"]), 0)
        self.assertEqual(panel_cli.main(["--url", self.url, "step", "-n", "2"]), 0)
        self.assertEqual(panel_cli.main(["--url", self.url, "cycle", "-n", "3"]), 0)
        self.assertEqual(panel_cli.main(["--url", self.url, "run", "500"]), 0)
        self.assertEqual(panel_cli.main(["--url", self.url, "capture", "256"]), 0)
        self.assertEqual(self.sim.capture_cycles, 256)

        self.assertEqual(panel_cli.main(["--url", self.url, "tty", "Z", "--cr"]), 0)
        self.assertEqual(self.sim.tty_sent, ["Z\r"])

        self.assertEqual(panel_cli.main(["--url", self.url, "boot-monitor"]), 0)
        self.assertTrue(self.sim.running)
        self.assertFalse(self.sim.substitution)

        self.assertEqual(panel_cli.main(["--url", self.url, "pause"]), 0)
        self.assertFalse(self.sim.running)

    def test_tui_render_and_keys(self) -> None:
        client = panel_client.MicralClient(self.url)
        st = client.state()
        ui = panel_tui.TuiState(connected=True, show_help=True)
        lines = panel_tui.render_lines(st, ui, width=90, height=24)
        text = "\n".join(line for line, _ in lines)
        self.assertIn("R2E MICRAL N", text)
        self.assertIn("ASR-33 TELETYPE", text)
        self.assertIn("M: ", text)
        self.assertIn("Help:", text)

        worker = DummyWorker()
        self.assertTrue(panel_tui._handle_key("a", ui, worker, st))
        self.assertTrue(panel_tui._handle_key("7", ui, worker, st))
        self.assertTrue(panel_tui._handle_key("t", ui, worker, st))
        self.assertTrue(panel_tui._handle_key("M", ui, worker, st))
        self.assertTrue(panel_tui._handle_key("\x1b", ui, worker, st))
        self.assertTrue(panel_tui._handle_key(":", ui, worker, st))
        for ch in "poke 1002 ff\r":
            self.assertTrue(panel_tui._handle_key(ch, ui, worker, st))
        self.assertFalse(panel_tui._handle_key("Q", ui, worker, st))
        self.assertIn(("control", ("AUTO", {})), worker.events)
        self.assertIn(("control", ("INPUT", {"value": st["panelInput"] ^ 0x80})), worker.events)
        self.assertIn(("tty", "M"), worker.events)
        self.assertIn(("control", ("POKE", {"address": 0x1002, "value": 0xFF})), worker.events)


if __name__ == "__main__":
    unittest.main()
