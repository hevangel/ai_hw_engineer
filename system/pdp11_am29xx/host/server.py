#!/usr/bin/env python3
"""Local HTTP front panel for the PDP-11/20 (KA11) Am29xx machine.

Serves the panel page and proxies a fixed command set to the Verilator model
(`Vpdp11_am29xx --server`) over stdin/stdout. The RTL is the only source of
machine state; the page never interprets PDP-11/20 (KA11) instructions.
"""
import json
import os
import re
import subprocess
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

ROOT = Path(__file__).resolve().parents[1]
SIM = ROOT / "work/obj/Vpdp11_am29xx"
DEMO = ROOT / "work/demo.img"
ALLOWED = re.compile(
    r"^(STATE|TTY|HIST|RUN \d{1,7}|STEP \d{1,5}|START [0-7]{1,6}|HALT [01]|CONT|"
    r"SW [0-7]{1,6}|DEPOSIT [0-7]{1,6} [0-7]{1,6}|EXAMINE [0-7]{1,6}|KEY [0-9a-fA-F]{2,64}|"
    r"LOAD DEMO)$")


class Simulator:
    def __init__(self):
        self.lock = threading.RLock()
        self.process = subprocess.Popen(
            [str(SIM), "--server", "--image", str(DEMO)], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=(ROOT / "work/server_simulator.log").open("w"),
            text=True, bufsize=1, cwd=ROOT)
        # Start the demonstration and run it to its keyboard loop so a fresh
        # page opens on a representative machine state.
        self.command("START 1000")
        self.command("RUN 400000")

    def command(self, line):
        with self.lock:
            if line == "LOAD DEMO":
                line = f"LOAD {DEMO}"
            if self.process.poll() is not None:
                raise RuntimeError("RTL simulator exited; see work/server_simulator.log")
            self.process.stdin.write(line + "\n")
            self.process.stdin.flush()
            reply = self.process.stdout.readline()
            if not reply:
                raise RuntimeError("RTL simulator returned no reply")
            return json.loads(reply)

    def state(self):
        with self.lock:
            state = self.command("STATE")
            state["tty"] = self.command("TTY")["tty"]
            state.update(self.command("HIST"))
            return state


def main():
    sim = Simulator()

    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(ROOT / "host/web"), **kwargs)

        def log_message(self, *args):
            pass

        def end_headers(self):
            self.send_header("Cache-Control", "no-store, max-age=0")
            super().end_headers()

        def do_GET(self):
            parts = urlsplit(self.path)
            if parts.path in ("/", "/index.html"):
                page = (ROOT / "host/web/index.html").read_text()
                blob = json.dumps(sim.state()).replace("</", "<\\/")
                page = page.replace(
                    '<script id="bootstrap" type="application/json">{}</script>',
                    f'<script id="bootstrap" type="application/json">{blob}</script>')
                data = page.encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            elif parts.path == "/api/state":
                self._json(sim.state())
            elif parts.path == "/api/command":
                command = (parse_qs(parts.query).get("c") or [""])[0]
                if not ALLOWED.match(command):
                    self._json({"ok": False, "error": f"rejected command {command!r}"})
                    return
                try:
                    self._json(sim.command(command))
                except Exception as exc:  # surfaced to the panel
                    self._json({"ok": False, "error": str(exc)})
            else:
                super().do_GET()

        def _json(self, payload):
            data = json.dumps(payload).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    port = int(os.environ.get("PDP11_PORT", "8111"))
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"PDP-11/20 (KA11) panel on http://127.0.0.1:{port}/", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
