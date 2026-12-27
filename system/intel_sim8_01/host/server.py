#!/usr/bin/env python3
"""HTTP front panel for the persistent Verilator SIM8-01 process."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import subprocess
import threading

system = Path(__file__).resolve().parents[1]
simulator = os.environ.get("SIM8_SIMULATOR", str(system / "build/obj_host/Vsim8_01"))
host = os.environ.get("SIM8_HOST", "127.0.0.1")
port = int(os.environ.get("SIM8_PORT", "8082"))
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
                if last_state and last_state.get("running"):
                    self.send_json(command("RUN 4000"))
                else:
                    self.send_json(command("STATE"))
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        elif self.path == "/api/health":
            self.send_json({"ok": process.poll() is None})
        else:
            super().do_GET()

    def do_POST(self):
        if self.path == "/api/tty":
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length > 1024:
                    raise ValueError("request too large")
                body = json.loads(self.rfile.read(length))
                text = body.get("text")
                if not isinstance(text, str) or len(text) > 256:
                    raise ValueError("invalid teletype input")
                for ch in text:
                    command(f"TTYIN {ord(ch) & 255}")
                self.send_json(command("STATE"))
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
            return
        if self.path == "/api/tape":
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length > 1 << 20:
                    raise ValueError("request too large")
                body = json.loads(self.rfile.read(length))
                data = body.get("data")
                if not isinstance(data, str):
                    raise ValueError("invalid tape data")
                raw = bytes.fromhex(data)
                tmp = system / "build/upload.tape"
                tmp.write_bytes(raw)
                self.send_json(command(f"TAPEFILE {tmp}"))
                self.send_json(command("TAPEPACE 1"))
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
            return
        if self.path != "/api/control":
            self.send_json({"error": "unknown endpoint"}, 404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length > 1024:
                raise ValueError("request too large")
            body = json.loads(self.rfile.read(length))
            action = body.get("action")
            value = int(body.get("value", 0))
            address = int(body.get("address", 0))
            if action in {"AUTO", "PAUSE", "STEP", "CYCLE", "RESET"}:
                line = action
            elif action == "JAM" and 0 <= value <= 255:
                line = f"JAM {value} 1"
            elif action == "POKE" and 0 <= address < 16384 and 0 <= value <= 255:
                line = f"POKE {address} {value}"
            else:
                raise ValueError("invalid control")
            self.send_json(command(line))
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            self.send_json({"error": str(exc)}, 400)
        except Exception as exc:
            self.send_json({"error": str(exc)}, 500)


try:
    if host not in ("127.0.0.1", "localhost", "::1"):
        print(f"WARNING: binding the SIM8-01 panel to {host}:{port} exposes it "
              f"beyond this machine; set SIM8_HOST=127.0.0.1 to restrict it.",
              flush=True)
    print(f"SIM8-01 panel: http://{host}:{port}/", flush=True)
    ThreadingHTTPServer((host, port), Handler).serve_forever()
finally:
    if process.poll() is None:
        process.stdin.write("QUIT\n")
        process.stdin.flush()
        process.wait(timeout=2)
