"""Common transport for the early machines. The simulator owns all machine state."""

import argparse
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from sim_host import Runner, Simulator, int_field, make_server, serve_forever


class Panel:
    def __init__(self, root):
        self.config = c = json.loads((root / "host/panel.json").read_text())
        work = root / "work"
        work.mkdir(exist_ok=True)
        subprocess.run(
            [
                "iverilog",
                "-g2012",
                "-I",
                HERE,
                f"-DDEPTH={c['depth']}",
                "-o",
                work / "panel",
                root / "src/system_top.sv",
                HERE / "tb_top.sv",
            ],
            check=True,
        )
        self.sim = Simulator(
            ["vvp", work / "panel"], cwd=root, log_path=work / "panel.log"
        )
        self.runner = Runner(
            self.sim,
            lambda n: f"RUN {n}",
            progress="cycles",
            real_rate=None,
            max_batch=1024,
            collect=self.collect,
        )
        self.runner.act(self.control({"action": "RESET"}))

    def collect(self, sim, state):
        if state["cycles"] == 0:
            self.history = []
            self.points = []
            self.cards = []
            self.paper = ""
        if "tape" in self.config:
            # Count comes from the reader, independent of the editor contents.
            state["frames"] = (int(state["acc"], 16) >> 23) & 1023
            state["length"] = int(state["acc"], 16) >> 33
        for row in state["trace"]:
            self.history.append(row)
            if "deck" in self.config and int(row[1], 16) >> 80:
                self.cards.append([row[1][1:11], row[1][11:21]])
                self.cards = self.cards[-200:]
            if self.config["fmt"] == "scope":
                sample = int(row[1], 16)
                if sample >> 32:
                    self.points.append([(sample >> 16) & 65535, sample & 65535])
                    self.points = self.points[-2048:]
            if self.config["fmt"] == "printer" and (int(row[1], 16) >> 22) & 1:
                code = int(row[1], 16) >> 17 & 31
                self.paper += (
                    "0123456789"[code]
                    if code < 10
                    else {20: " ", 24: "\n"}.get(code, "")
                )
        self.history = self.history[-16:]
        self.paper = self.paper[-4096:]
        state.update(
            cards=self.cards.copy(),
            points=self.points.copy(),
            history=self.history.copy(),
            paper=self.paper,
        )
        if state["halted"] or state["fault"]:
            self.runner.set_running(False)
        if not self.runner.running:
            state["memory"] = sim.command("WINDOW")["trace"]

    def control(self, body):
        c = self.config
        action = body["action"]
        self.runner.set_running(False)
        if action == "RESET" or (action == "MOUNT" and "tape" in c):
            commands = ["RESET"] + [f"PUT {a} {v}" for a, v in c["image"].items()]
            if "tape" in c:
                source = (
                    body.get("source") if action == "MOUNT" else " ".join(c["tape"])
                )
                if not isinstance(source, str):
                    raise ValueError("Enter the tape symbols")
                symbols = "".join(source.split()).upper()
                if not 1 <= len(symbols) <= 1023:
                    raise ValueError("Tape must contain 1 to 1023 characters")
                # Punch each symbol independently. The RTL loader handles
                # address conversion, instruction assembly and termination.
                for i, char in enumerate(symbols):
                    if char in "0123456789":
                        code = int(char)
                    elif char in c["alphabet"]:
                        code = c["alphabet"].index(char)
                    else:
                        raise ValueError(f"Unknown tape symbol {char}")
                    commands.append(f"PUT {1024+i} {code:x}")
                commands.append(f"PUT {1024+len(symbols)} 20")
            return commands
        if action == "DECK" and "deck" in c:
            return ["RESET"] + [f"PUT {a} {v}" for a, v in c["deck"].items()]
        if action == "STEP":
            return "RUN 1"
        if action == "PUT":
            addr = int_field(body, "address", 0, c["depth"] - 1)
            if not isinstance(body.get("word"), str):
                raise ValueError("Expected hexadecimal digits")
            word = int(body["word"], 16)
            if not 0 <= word < 1 << c["width"]:
                raise ValueError("Word exceeds register width")
            return f"PUT {addr} {word:x}"
        return None

    def serve(self, port):
        self.runner.start()
        server = make_server(
            web_root=HERE / "web",
            runner=self.runner,
            control=self.control,
            bind="127.0.0.1",
            port=port,
            get_routes={"/api/panel": lambda *_: (200, self.config)},
        )
        serve_forever(server, self.runner, self.config["title"])


def main(root):
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8080)
    Panel(root).serve(parser.parse_args().port)
