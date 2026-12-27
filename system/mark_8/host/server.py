#!/usr/bin/env python3
"""HTTP front panel for the persistent Verilator Mark-8 process.

The browser only presents switches, LEDs and a memory window. All CPU,
memory, latch and interrupt behavior lives in the RTL; this server translates
panel actions into the simulator's private line protocol.
"""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import subprocess
import threading

system = Path(__file__).resolve().parents[1]
simulator = os.environ.get("MARK8_SIMULATOR", str(system / "build/obj_panel/Vmark8"))
# The console is a development tool: bind to loopback unless the operator
# explicitly overrides the host.
host = os.environ.get("MARK8_HOST", "127.0.0.1")
port = int(os.environ.get("MARK8_PORT", "8080"))
process = subprocess.Popen([simulator], stdin=subprocess.PIPE,
                           stdout=subprocess.PIPE, text=True, bufsize=1)
lock = threading.Lock()
last_state = None


def command(line):
    global last_state
    with lock:
        if process.poll() is not None:
            raise RuntimeError("simulator exited")
        process.stdin.write(line + "\n")
        process.stdin.flush()
        result = process.stdout.readline()
        if not result:
            raise RuntimeError("simulator returned no state")
        last_state = json.loads(result)
        return last_state


class Handler(SimpleHTTPRequestHandler):
    # The panel polls every 250 ms; HTTP/1.0 would open and close a socket per
    # request and exhaust the host's socket buffers. Keep-alive reuses one
    # connection, and every response here sets Content-Length.
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(system / "host/web"), **kwargs)

    def send_json(self, result, code=200):
        data = json.dumps(result).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/api/state":
            try:
                # One poll runs a burst of RTL clocks while RUN is selected.
                self.send_json(command(
                    "RUN 20000" if last_state and last_state["running"] else "STATE"))
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        elif self.path == "/api/health":
            self.send_json({"ok": process.poll() is None})
        elif self.path.startswith("/api/memory"):
            try:
                from urllib.parse import parse_qs, urlparse
                query = parse_qs(urlparse(self.path).query)
                start = int(query.get("start", ["0"])[0])
                count = int(query.get("count", ["16"])[0])
                if not 0 <= start <= 0x3FFF or not 0 <= count <= 256:
                    raise ValueError("address or count out of range")
                with lock:
                    if process.poll() is not None:
                        raise RuntimeError("simulator exited")
                    process.stdin.write(f"PEEK {start} {count}\n")
                    process.stdin.flush()
                    result = process.stdout.readline()
                    if not result:
                        raise RuntimeError("simulator returned no state")
                self.send_json(json.loads(result))
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        else:
            super().do_GET()

    def do_POST(self):
        if self.path not in ("/api/control", "/api/load"):
            self.send_json({"error": "unknown endpoint"}, 404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length > 16384:
                raise ValueError("request too large")
            body = json.loads(self.rfile.read(length) or b"{}")

            if self.path == "/api/load":
                address = int(body.get("address", 0))
                data = body.get("bytes")
                if not isinstance(data, list) or not data:
                    raise ValueError("invalid program bytes")
                if not 0 <= address <= 0x3FFF or len(data) > 0x4000:
                    raise ValueError("program out of range")
                for i, value in enumerate(data):
                    value = int(value)
                    if not 0 <= value <= 255:
                        raise ValueError("invalid byte")
                    command(f"POKE {(address + i) & 0x3FFF} {value}")
                self.send_json(command("STATE"))
                return

            action = body.get("action")
            if action == "MODE":
                line = f"MODE {int(bool(body.get('jam')))} {int(bool(body.get('run')))}"
            elif action == "SR":
                value = int(body.get("value", 0))
                if not 0 <= value <= 255:
                    raise ValueError("invalid switch register")
                line = f"SR {value}"
            elif action == "INPORT":
                p = int(body.get("port", 0))
                value = int(body.get("value", 0))
                if p not in (0, 1) or not 0 <= value <= 255:
                    raise ValueError("invalid input port")
                line = f"INPORT {p} {value}"
            elif action == "POKE":
                address = int(body.get("address", 0))
                value = int(body.get("value", 0))
                if not 0 <= address <= 0x3FFF or not 0 <= value <= 255:
                    raise ValueError("invalid poke")
                line = f"POKE {address} {value}"
            elif action in {"LAH", "LAL", "DEPOSIT", "EXAMINE", "INTERRUPT",
                            "STEP", "RUN", "PAUSE", "RESET"}:
                line = action
            else:
                raise ValueError("invalid control")
            self.send_json(command(line))
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            self.send_json({"error": str(exc)}, 400)
        except Exception as exc:
            self.send_json({"error": str(exc)}, 500)


try:
    if host not in ("127.0.0.1", "localhost", "::1"):
        print(f"WARNING: binding the Mark-8 console to {host}:{port} exposes it "
              f"beyond this machine; set MARK8_HOST=127.0.0.1 to restrict it.",
              flush=True)
    print(f"Mark-8 front panel: http://{host}:{port}/", flush=True)
    ThreadingHTTPServer((host, port), Handler).serve_forever()
finally:
    if process.poll() is None:
        process.stdin.write("QUIT\n")
        process.stdin.flush()
        process.wait(timeout=2)
