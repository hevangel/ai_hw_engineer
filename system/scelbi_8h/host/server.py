#!/usr/bin/env python3
"""HTTP console for the persistent Verilator SCELBI 8H process.

The simulator binary is the shared SCELBI board built with
MEM_BYTES=4096 (see scripts/run_system.sh); the panel is presentation
only and all machine behaviour comes from the RTL. The default image
is the 8H Users Manual light-flasher program; LOAD DIAGNOSTIC in the
panel pokes the manual's memory-test program through /api/control.
"""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import subprocess
import threading

system = Path(__file__).resolve().parents[1]
simulator = os.environ.get("SCELBI_SIMULATOR", str(system / "build/obj_dir/Vscelbi_8b"))
image = os.environ.get("SCELBI_IMAGE", str(system / "build/flash.hex"))
label = os.environ.get("SCELBI_LABEL", "SCELBI 8H")
mem_bytes = int(os.environ.get("SCELBI_MEM_BYTES", "4096"))
# The console is a development tool: bind to loopback unless the operator
# explicitly overrides the host.
host = os.environ.get("SCELBI_HOST", "127.0.0.1")
port = int(os.environ.get("SCELBI_PORT", "8080"))
process = subprocess.Popen([simulator, f"+image={image}"], stdin=subprocess.PIPE,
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

# The 8008 runs whenever a panel poll drives it; start in AUTO so the first
# poll boots SCELBAL.
command("AUTO")

class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=os.environ.get("SCELBI_WEB_DIR", str(system / "host/web")), **kwargs)

    def send_json(self, result, code=200):
        data = json.dumps(result).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/api/tapestat":
            # TAPESTAT returns its own JSON line from the simulator.
            with lock:
                if process.poll() is not None:
                    raise RuntimeError("simulator exited")
                process.stdin.write("TAPESTAT\n")
                process.stdin.flush()
                result = process.stdout.readline()
                if not result:
                    raise RuntimeError("simulator returned no state")
            self.send_json(json.loads(result))
            return
        if self.path == "/api/state":
            try:
                # One poll runs ~8 clocks per old machine cycle: the native 8008 takes
                # T1-T3 plus T4/T5 per cycle.
                self.send_json(command("RUN 200000" if last_state and last_state["running"] else "STATE"))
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
                    raise ValueError("invalid keyboard input")
                for ch in text:
                    command(f"TTYIN {ord(ch) & 255}")
                self.send_json(command("STATE"))
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
            return
        if self.path == "/api/load":
            # Type a program listing into SCELBAL through the console,
            # converting newlines to carriage returns (what the ASR-33 sends).
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length > 16384:
                    raise ValueError("request too large")
                body = json.loads(self.rfile.read(length))
                text = body.get("text")
                if not isinstance(text, str) or not text:
                    raise ValueError("invalid program text")
                for ch in text.upper().replace("\r\n", "\n").replace("\n", "\r"):
                    command(f"TTYIN {ord(ch) & 255}")
                self.send_json(command("STATE"))
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
            return
        if self.path == "/api/tape":
            # Load a paper-tape image into the reader. The file must live in
            # the system folder (no path traversal).
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length > 4096:
                    raise ValueError("request too large")
                body = json.loads(self.rfile.read(length) or b"{}")
                name = body.get("file")
                if not isinstance(name, str) or "/" in name or "\\" in name:
                    raise ValueError("invalid tape file")
                path = system / "build" / name
                if not path.is_file():
                    raise ValueError(f"no such tape: {name}")
                with lock:
                    if process.poll() is not None:
                        raise RuntimeError("simulator exited")
                    process.stdin.write(f"TAPERUN {path}\n")
                    process.stdin.flush()
                    result = process.stdout.readline()
                    if not result:
                        raise RuntimeError("simulator returned no state")
                self.send_json(json.loads(result))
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
            elif action == "TRAP" and 0 <= address < mem_bytes:
                line = f"TRAP {int(bool(body.get('enabled')))} {address}"
            elif action == "POKE" and 0 <= address < mem_bytes and 0 <= value <= 255:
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
        print(f"WARNING: binding the {label} console to {host}:{port} exposes it "
              f"beyond this machine; set SCELBI_HOST=127.0.0.1 to restrict it.",
              flush=True)
    print(f"{label} console ({mem_bytes} bytes RAM): http://{host}:{port}/", flush=True)
    ThreadingHTTPServer((host, port), Handler).serve_forever()
finally:
    if process.poll() is None:
        process.stdin.write("QUIT\n")
        process.stdin.flush()
        process.wait(timeout=2)
