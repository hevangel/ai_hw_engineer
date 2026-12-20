"""Serve the browser front panel and the captured RTL trace."""
import argparse
import json
import re
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit


def instructions(path):
    result = {0xFFF0: "ljmp 0xf000:0x0000"}
    for line in path.read_text().splitlines():
        match = re.match(r"\s*([0-9a-f]+):\s+((?:[0-9a-f]{2}\s+)+)(\S.*)?", line)
        if match and match[3]:
            ip = int(match[1], 16)
            instruction = " ".join(match[3].split())
            if match[2].startswith("9b ") and instruction.startswith("f") and instruction != "fwait":
                # Objdump combines FWAIT with the following no-wait x87 opcode.
                result[ip] = "fwait"
                result[ip + 1] = "fn" + instruction[1:]
            else:
                result[ip] = instruction
    return result


VGA_FRAME_SIZE = 64 + 768 + 4 * 65536


class PanelHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, trace, doom_run, **kwargs):
        self.trace = trace
        self.doom_run = doom_run
        super().__init__(*args, directory=Path(__file__).with_name("web"), **kwargs)

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/api/trace":
            return self.send_data("application/json", self.trace)
        if path == "/api/doom" and self.doom_run is not None:
            return self.send_doom_status()
        match = re.fullmatch(r"/api/doom/(\d{9,10})", path)
        if match and self.doom_run is not None:
            frame_path = self.doom_run / f"frame-{match[1]}.raw"
            if frame_path.is_file() and frame_path.stat().st_size == VGA_FRAME_SIZE:
                return self.send_data("application/octet-stream", frame_path.read_bytes())
            return self.send_error(404, "VGA frame unavailable")
        return super().do_GET()

    def send_doom_status(self):
        with (self.doom_run / "run.log").open("rb") as log:
            log.seek(max(0, log.seek(0, 2) - 16384))
            tail = log.read().decode(errors="replace")
        cycles = re.findall(r"^Doom clock (\d+):", tail, re.MULTILINE)
        frames = [
            frame.stem.removeprefix("frame-")
            for frame in self.doom_run.glob("frame-*.raw")
            if re.fullmatch(r"frame-\d{9,10}", frame.stem) and frame.stat().st_size == VGA_FRAME_SIZE
        ]
        failed = "Aborting..." in tail or "Simulation failed (exit " in tail
        running = not failed and "Run stopped at " not in tail
        result = {
            "cycle": int(cycles[-1]) if cycles else 0,
            "frame": max(frames, key=int, default=None),
            "running": running,
            "failed": failed,
        }
        self.send_data("application/json", json.dumps(result).encode())

    def send_data(self, content_type, data):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("disassembly", type=Path)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", default=3000, type=int)
    parser.add_argument("--doom-run", type=Path,
                        help="directory with run.log and frame-<cycle>.raw from the Doom RTL run")
    args = parser.parse_args()
    if args.doom_run is not None and not (args.doom_run / "run.log").is_file():
        parser.error("--doom-run must contain run.log")
    states = json.loads(args.trace.read_text())
    listing = instructions(args.disassembly)
    for state in states:
        state["instruction"] = listing.get(state["previousIp"], "") if state["step"] else ""
    handler = partial(PanelHandler, trace=json.dumps(states).encode(), doom_run=args.doom_run)
    with ThreadingHTTPServer((args.bind, args.port), handler) as server:
        print(f"i486DX front panel at http://{args.bind}:{server.server_port}", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
