#!/usr/bin/env python3
"""HTTP front panel and Surfer waveform server for the persistent Verilator Micral N."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit
import json
import os
import subprocess
import threading

system = Path(__file__).resolve().parents[1]
simulator = os.environ.get("MICRAL_SIMULATOR", str(system / "build/obj_dir/Vmicral_n"))
image = os.environ.get("MICRAL_IMAGE", str(system / "build/mo5_input_output.hex"))
# The panel is a development tool: bind to loopback unless the operator
# explicitly overrides the host.
host = os.environ.get("MICRAL_HOST", "127.0.0.1")
port = int(os.environ.get("MICRAL_PORT", "8080"))
surfer_root = Path(os.environ.get("MICRAL_SURFER_DIR", "/opt/surfer/webapp")).resolve()
waveform_path = Path(
    os.environ.get("MICRAL_FST_PATH", str(system / "build" / f"micral-waveform-{port}.fst"))
)
waveform_path.parent.mkdir(parents=True, exist_ok=True)
quiet = os.environ.get("MICRAL_QUIET", "0") == "1"

process = subprocess.Popen(
    [simulator, f"+image={image}"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    text=True,
    bufsize=1,
    env={**os.environ, "MICRAL_FST_PATH": str(waveform_path)},
)
lock = threading.Lock()
last_state = None


def query_raw(line):
    with lock:
        if process.poll() is not None:
            raise RuntimeError("simulator exited")
        process.stdin.write(line + "\n")
        process.stdin.flush()
        result = process.stdout.readline()
        if not result:
            raise RuntimeError("simulator returned no response")
        return json.loads(result)


def command(line):
    global last_state
    res = query_raw(line)
    last_state = res
    return res


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(system / "host/web"), **kwargs)

    def log_message(self, format, *args):  # noqa: A002
        if not quiet:
            super().log_message(format, *args)

    def translate_path(self, path):
        name = unquote(urlsplit(path).path)
        if name.startswith("/surfer/"):
            candidate = (surfer_root / name[len("/surfer/"):]).resolve()
            if not candidate.is_relative_to(surfer_root):
                return str(surfer_root / "not-found")
            return str(candidate)
        return super().translate_path(path)

    def send_payload(self, payload, code=200, kind="application/json", version=None, head=False):
        data = json.dumps(payload).encode() if kind == "application/json" else payload
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        if version is not None:
            self.send_header("X-Waveform-Version", str(version))
        self.end_headers()
        if not head:
            self.wfile.write(data)

    def send_json(self, result, code=200):
        self.send_payload(result, code=code, kind="application/json")

    def serve_waveform(self, head=False):
        st = command("STATE")
        version = int(st.get("captureVersion", 0))
        if not version or not waveform_path.is_file():
            self.send_payload({"error": "Capture a waveform first"}, code=404, head=head)
            return
        data = waveform_path.read_bytes()
        self.send_payload(data, code=200, kind="application/octet-stream", version=version, head=head)

    def do_HEAD(self):
        if urlsplit(self.path).path == "/waveform.fst":
            try:
                self.serve_waveform(head=True)
            except Exception as exc:
                self.send_payload({"error": str(exc)}, code=500, head=True)
        else:
            super().do_HEAD()

    def do_GET(self):
        parsed = urlsplit(self.path)
        if parsed.path == "/waveform.fst":
            try:
                self.serve_waveform()
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        elif parsed.path == "/api/state":
            try:
                # One poll runs ~8 clocks per old machine cycle: the native 8008 takes
                # T1-T3 plus T4/T5 per cycle.
                self.send_json(command("RUN 9600" if last_state and last_state["running"] else "STATE"))
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        elif parsed.path == "/api/memory":
            try:
                params = parse_qs(parsed.query)
                addr = int(params.get("addr", ["0"])[0], 0)
                length = int(params.get("len", ["16"])[0], 0)
                if not 0 <= addr < 16384 or not 1 <= length <= 256:
                    raise ValueError("memory query requires addr 0..16383 and len 1..256")
                self.send_json(query_raw(f"PEEK {addr} {length}"))
            except (ValueError, TypeError) as exc:
                self.send_json({"error": str(exc)}, 400)
            except Exception as exc:
                self.send_json({"error": str(exc)}, 500)
        elif parsed.path == "/api/health":
            self.send_json({
                "ok": process.poll() is None,
                "surfer": (surfer_root / "index.html").is_file(),
                "image": Path(image).name,
            })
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
            elif action == "INPUT" and 0 <= value <= 255:
                line = f"INPUT {value}"
            elif action == "SUB" and 0 <= value <= 255:
                line = f"SUB {int(bool(body.get('enabled')))} {value}"
            elif action == "TRAP" and 0 <= address < 16384:
                line = f"TRAP {int(bool(body.get('enabled')))} {address}"
            elif action == "POKE" and 0 <= address < 16384 and 0 <= value <= 255:
                line = f"POKE {address} {value}"
            elif action == "CAPTURE":
                cycles = int(body.get("cycles", 512))
                if not 1 <= cycles <= 65536:
                    raise ValueError("capture requires 1..65536 cycles")
                line = f"CAPTURE {cycles}"
            elif action == "BURST":
                cycles = int(body.get("cycles", 1200))
                if not 1 <= cycles <= 100000:
                    raise ValueError("burst requires 1..100000 cycles")
                line = f"BURST {cycles}"
            else:
                raise ValueError("invalid control")
            self.send_json(command(line))
        except (ValueError, TypeError, json.JSONDecodeError) as exc:
            self.send_json({"error": str(exc)}, 400)
        except Exception as exc:
            self.send_json({"error": str(exc)}, 500)


try:
    if host not in ("127.0.0.1", "localhost", "::1"):
        print(f"WARNING: binding the Micral N panel to {host}:{port} exposes it "
              f"beyond this machine; set MICRAL_HOST=127.0.0.1 to restrict it.",
              flush=True)
    print(f"Micral N panel: http://{host}:{port}/", flush=True)
    ThreadingHTTPServer((host, port), Handler).serve_forever()
finally:
    if process.poll() is None:
        process.stdin.write("QUIT\n")
        process.stdin.flush()
        process.wait(timeout=2)
