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


class PanelHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, trace, **kwargs):
        self.trace = trace
        super().__init__(*args, directory=Path(__file__).with_name("web"), **kwargs)

    def do_GET(self):
        if urlsplit(self.path).path != "/api/trace":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(self.trace)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(self.trace)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("disassembly", type=Path)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", default=3000, type=int)
    args = parser.parse_args()
    states = json.loads(args.trace.read_text())
    listing = instructions(args.disassembly)
    for state in states:
        state["instruction"] = listing.get(state["previousIp"], "") if state["step"] else ""
    handler = partial(PanelHandler, trace=json.dumps(states).encode())
    with ThreadingHTTPServer((args.bind, args.port), handler) as server:
        print(f"i486DX front panel at http://{args.bind}:{server.server_port}", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
