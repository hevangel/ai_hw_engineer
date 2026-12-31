"""Common transport for the early machines. The simulator owns all machine state."""

import argparse
import base64
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from sim_host import Runner, Simulator, int_field, make_server, serve_forever


def eniac_rows(body, unit):
    # The fixed-size image fits all 624 settings in the 4096-byte control body.
    # Table-major, then row, then A/B, with signed three-byte big-endian values.
    if "switchImage" not in body:
        if unit:
            raise ValueError("Tables 2 and 3 need the full switch image")
        return body.get("switches")
    image = body["switchImage"]
    if not isinstance(image, str):
        raise ValueError("Expected a base64 switch image")
    data = base64.b64decode(image, validate=True)
    if len(data) != 3 * 104 * 2 * 3:
        raise ValueError("Expected three complete function tables")
    start = unit * 104 * 6
    return [
        [int.from_bytes(data[k : k + 3], "big", signed=True) for k in (i, i + 3)]
        for i in range(start, start + 104 * 6, 6)
    ]


def eniac_switches(rows, unit):
    """Load two banks of signed six-place switches, ordered from -2 to 101."""
    if not isinstance(rows, list) or len(rows) != 104:
        raise ValueError("The table needs 104 rows")
    for i, row in enumerate(rows):
        if not isinstance(row, list) or len(row) != 2:
            raise ValueError(f"Row {i-2} needs A and B entries")
        for bank, value in enumerate(row):
            if type(value) is not int or abs(value) > 999999:
                raise ValueError(f"Use signed six-digit integers in row {i-2}")
            yield f"PUT {32+unit*208+bank*104+i} {int(value<0)}{abs(value):06d}"


def multiplier_factors(card):
    """§2.3 in card order, converted from counter readings to magnitudes with sign."""
    if card == 1:
        return 0, 1111111111
    if card <= 82:
        row, col = divmod(card - 2, 9)
        return int(str(row + 1) * 10), int(str(col + 1) * 10)
    positive, negative = 1111111111, -8888888889
    return (positive if card == 83 else negative, positive if card == 84 else negative)


def eniac_deck(text, limit):
    """Punch signed magnitudes. A dash leaves the entire field blank."""
    if not isinstance(text, str) or not 1 <= len(text.strip().splitlines()) <= limit:
        raise ValueError(f"Load 1 to {limit} cards")
    cards = text.strip().splitlines()
    addr = 672
    for i, line in enumerate(cards, 1):
        fields = line.split()
        if len(fields) != 8:
            raise ValueError(f"Card {i} needs eight groups A–H")
        for field in fields:
            digits = field.removeprefix("-")
            if field == "-":
                masks = [0] * 10
            elif len(digits) <= 10 and digits.isascii() and digits.isdecimal():
                masks = [1 << int(d) for d in digits.zfill(10)]
                if field.startswith("-"):
                    masks[0] |= 1024
            else:
                raise ValueError(
                    f"Card {i} needs signed integers of up to ten digits or a dash"
                )
            for mask in masks:
                yield f"PUT {addr} {mask:x}"
                addr += 1
    yield f"PUT 663 {len(cards):x}"


def eniac_patch(body, *, limit=8):
    """Translate labelled patch settings into switch deposits."""
    stages = body.get("stages")
    if not isinstance(stages, str) or not 1 <= len(stages.strip().splitlines()) <= 8:
        raise ValueError("Enter one to eight stages")
    passes = int_field(body, "passes", 1, 99)
    commands = ["RESET", f"PUT 23 {passes:x}"]
    for i in (21, 22):
        value = int_field(body, f"card{i}", -9999999999, 9999999999)
        commands.append(f"PUT {i} {int(value < 0)}{value % 10000000000:010d}")
    lines = stages.strip().splitlines()
    if any(line.strip().upper() == "READ" for line in lines):
        commands.extend(eniac_deck(body.get("hopper"), limit))
    loaded = set()
    for i, line in enumerate(lines):
        fields = line.upper().split()
        if len(fields) in (4, 5) and fields[0] == "TABLE":
            unit = int(fields[1]) - 1 if len(fields) == 5 else 0
            if unit not in (0, 1, 2):
                raise ValueError("Choose function table 1, 2 or 3")
            bank, offset, repeat = fields[-3:]
            count = int(repeat)
            if bank not in ("A", "B") or not 1 <= count <= 99:
                raise ValueError("Choose bank A or B and 1–99 reads")
            if offset == "PAIR":
                if count % 2:
                    raise ValueError("PAIR requires an even read count")
                selector = 16
            else:
                if not -2 <= int(offset) <= 2:
                    raise ValueError("Table offsets range from −2 to +2")
                selector = (int(offset) + 2) << 1
            if unit not in loaded:
                commands.extend(eniac_switches(eniac_rows(body, unit), unit))
                loaded.add(unit)
            word = (
                (1 << 35)
                | ((i == len(lines) - 1) << 33)
                | (count << 26)
                | (unit << 5)
                | selector
                | (bank == "B")
            )
            commands.append(f"PUT {24+i} {word:x}")
            continue
        if len(fields) == 3 and fields[0] in ("DIV", "ROOT"):
            op, places, rounding = fields
            if places not in ("4", "7", "8", "9", "10") or rounding not in (
                "RO",
                "NRO",
            ):
                raise ValueError("Choose 4, 7, 8, 9 or 10 places and RO or NRO")
            word = (
                (1 << 36)
                | ((i == len(lines) - 1) << 33)
                | ((op == "ROOT") << 5)
                | ((rounding == "RO") << 4)
                | int(places)
            )
            commands.append(f"PUT {24+i} {word:x}")
            continue
        if fields == ["PRINT"]:
            enabled = int_field(body, "printMask", 0, 65535, 65535)
            links = int_field(body, "coupling", 0, 32767, 0x552A)
            word = (
                (1 << 40)
                | (1 << 32)
                | ((i == len(lines) - 1) << 33)
                | (links << 16)
                | enabled
            )
            commands.append(f"PUT {24+i} {word:x}")
            continue
        single = {"MUL": 34, "READ": 37, "UNLOAD": 38, "PUNCH": 40}
        if len(fields) == 1 and fields[0] in single:
            word = (1 << single[fields[0]]) | ((i == len(lines) - 1) << 33)
            commands.append(f"PUT {24+i} {word:x}")
            continue
        if len(fields) != 4 or fields[1] not in ("A", "S", "R"):
            raise ValueError(f"Stage {i} needs source, A/S/R, receivers and count")
        src, mode, dest, n = fields
        source = {"C1": 21, "C2": 22, "J": 21, "K": 22}.get(src)
        if src in "ABCDEFGH" and len(src) == 1:
            source = 23 + ord(src) - ord("A")
        if source is None:
            source = int(src)
            if not 1 <= source <= 20:
                raise ValueError("Choose a source from 1–20, C1 or C2")
        targets = range(1, 21) if dest == "*" else set(map(int, dest.split(",")))
        if source in targets or not all(1 <= t <= 20 for t in targets):
            raise ValueError("Choose receivers 1–20 excluding the sender")
        count = int(n)
        if not 1 <= count <= 99:
            raise ValueError("Set the stage count to 1–99")
        if mode == "R" and count != 1:
            raise ValueError("Use count 1 for clear and receive")
        mask = sum(1 << (t - 1) for t in targets)
        word = (
            mask
            | source << 20
            | (mode == "R") << 39
            | (mode == "S") << 25
            | count << 26
            | (i == len(lines) - 1) << 33
        )
        commands.append(f"PUT {24+i} {word:x}")
    return commands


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
            self.printed = []
            self.partial_card = [0] * 80
            self.products = []
            self.product_high = None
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
            sample = int(row[1], 16)
            if self.config["fmt"] == "patch" and sample & (1 << 87):
                column = (sample >> 11) & 127
                self.partial_card[column] = sample & 2047
                if column == 0:
                    self.printed.append(self.partial_card)
                    self.partial_card = [0] * 80
            if self.config["fmt"] == "patch" and (sample >> 85) & 3:
                word = int(format(sample & ((1 << 41) - 1), "x"))
                if (sample >> 85) & 3 == 1:
                    self.product_high = (
                        word - 20000000000 if word >= 10000000000 else word
                    )
                else:
                    if self.product_high is None:
                        raise ValueError("Missing high product word")
                    self.products.append(str(self.product_high * 10000000000 + word))
                    self.product_high = None
            if self.config["fmt"] == "patch" and sample & (1 << 63):
                raw = int(format(sample & ((1 << 41) - 1), "x"))
                value = raw - 20000000000 if raw >= 10000000000 else raw
                self.cards.append(
                    [
                        str(1 + ((sample >> 69) & 3))
                        + ("B" if sample & (1 << 62) else "A"),
                        ((sample >> 55) & 127) - 2,
                        value,
                    ]
                )
                self.cards = self.cards[-200:]
            if self.config["fmt"] == "listing" and sample & 64:
                self.paper += self.config["charset"][sample & 63]
                if sample & 128:
                    self.paper = self.paper.rstrip(" ") + "\n"
            if self.config["fmt"] == "writer" and sample & 64:
                # Codes used by the Lincoln Writer example, not ASCII.
                code = sample & 63
                self.paper += {
                    19: "D",
                    20: "E",
                    23: "H",
                    27: "L",
                    30: "O",
                    33: "R",
                    38: "W",
                    46: ",",
                    48: "\n",
                    56: " ",
                }.get(code, "?")
            if "deck" in self.config and int(row[1], 16) >> 80:
                self.cards.append([row[1][1:11], row[1][11:21]])
                self.cards = self.cards[-200:]
            if self.config["fmt"] == "vector" and sample & (1 << 18):
                self.points.append([(sample >> 9) & 511, sample & 511])
                self.points = self.points[-2048:]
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
            products=self.products.copy(),
            cards=self.cards.copy(),
            points=self.points.copy(),
            history=self.history.copy(),
            paper=self.paper,
        )
        if self.config["fmt"] == "patch":
            state.update(
                printed=self.printed.copy(), partialCard=self.partial_card.copy()
            )
        if state["halted"] or state["fault"]:
            self.runner.set_running(False)
        if not self.runner.running:
            state["memory"] = sim.command("WINDOW")["trace"]
            if self.config["fmt"] == "patch":
                state["memory"] = state["memory"][:32]
                display = int(state["acc"], 16)
                size = (display >> 78) & 127
                stage = int(state["memory"][24 + state["pc"]], 16)
                if size and stage & (3 << 37):
                    done = (display >> 71) & 127
                    reading = bool(stage & (1 << 37)) and not state["halted"]
                    index = min(done, size - 1) if reading else max(0, done - 1)
                    start = 672 + 80 * index
                    state["reader"] = dict(
                        size=size,
                        index=index,
                        done=done,
                        column=(display >> 41) & 127 if reading else 80,
                        holes=[
                            int(sim.command(f"GET {a}")["word"], 16)
                            for a in range(start, start + 80)
                        ],
                        groups=[
                            sim.command(f"GET {a}")["word"] for a in range(664, 672)
                        ],
                    )
            watch = self.config["watch"]
            if watch >= len(state["memory"]):
                state["watched"] = sim.command(f"GET {watch}")["word"]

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
        if action == "DIVIDER" and c["fmt"] == "patch":
            op = body.get("operation")
            if op not in ("DIV", "ROOT"):
                raise ValueError("Choose division or square root")
            n = int_field(body, "numerator", -999999999, 999999999)
            d = (
                int_field(body, "denominator", -999999999, 999999999)
                if op == "DIV"
                else 0
            )
            places = int_field(body, "places", 4, 10)
            rounding = body.get("rounding")
            if rounding not in ("RO", "NRO"):
                raise ValueError("Choose RO or NRO")
            commands = eniac_patch(
                dict(stages=f"{op} {places} {rounding}", passes=1, card21=0, card22=0)
            )
            return commands + [
                f"PUT {i} {int(v<0)}{v%10000000000:010d}" for i, v in [(3, n), (5, d)]
            ]
        if action == "MULTIPLIER" and c["fmt"] == "patch":
            a, b = multiplier_factors(int_field(body, "card", 1, 85))
            return eniac_patch(dict(stages="MUL", passes=1, card21=0, card22=0)) + [
                f"PUT {i} {int(v<0)}{v%10000000000:010d}" for i, v in [(9, a), (10, b)]
            ]
        if action == "MULTIPLIER_DECK" and c["fmt"] == "patch":
            deck = "\n".join(
                f"{a} {b} - - - - - -" for a, b in map(multiplier_factors, range(1, 86))
            )
            return eniac_patch(
                dict(
                    stages="READ\nA R 9 1\nB R 10 1\nMUL\nPUNCH",
                    passes=85,
                    card21=0,
                    card22=0,
                    hopper=deck,
                ),
                limit=85,
            )
        if action == "PATCH" and c["fmt"] == "patch":
            return eniac_patch(body)
        if action == "CHECKPOINT" and c["fmt"] == "patch":
            return self.control({"action": "RESET"}) + ["RUN 18"]
        if action == "FILM" and c["fmt"] == "film":
            source = body.get("source")
            if not isinstance(source, str) or not 1 <= len(source.split()) <= 62:
                raise ValueError("Enter 1 to 62 film bytes")
            rows = source.split()
            if any(
                len(v) != 2 or any(ch not in "0123456789abcdefABCDEF" for ch in v)
                for v in rows
            ):
                raise ValueError("Use two hex digits per row")
            return (
                ["RESET"]
                + [f"PUT {a} {v}" for a, v in c["image"].items() if int(a) < 64]
                + [f"PUT {i} {v}" for i, v in enumerate(rows, 64)]
            )
        if action == "DECK" and "deck" in c:
            return ["RESET"] + [f"PUT {a} {v}" for a, v in c["deck"].items()]
        if action == "PEN" and c["fmt"] == "vector":
            x = int_field(body, "x", 0, 511)
            y = int_field(body, "y", 0, 511)
            return [f"PUT 126 {(x<<9)|y:x}", "PUT 127 1"]
        if action == "CARDS" and c["fmt"] == "listing":
            records = body.get("records")
            if not isinstance(records, list) or len(records) != 3:
                raise ValueError("Enter three card rows")
            commands = self.control({"action": "RESET"})
            for i, record in enumerate(records):
                if not isinstance(record, str) or len(record) > 80:
                    raise ValueError("A card holds 80 characters")
                for j, ch in enumerate(record.ljust(80)):
                    if ch not in c["charset"]:
                        raise ValueError(f"Unknown card character {ch}")
                    commands.append(f"PUT {100+i*1000+j} {c['charset'].index(ch):x}")
            return commands
        if action == "STEP":
            return "RUN 1"
        if action == "PUT":
            addr = int_field(body, "address", 0, c["depth"] - 1)
            if not isinstance(body.get("word"), str):
                raise ValueError("Expected hexadecimal digits")
            word = int(body["word"], 16)
            if c["fmt"] == "patch" and addr >= 32:
                raise ValueError("Use the function table editor for switch settings")
            if c["fmt"] == "patch" and 1 <= addr <= 22:
                if any(ch not in "0123456789" for ch in f"{word:x}"):
                    raise ValueError(
                        "Use ten decimal digits with an optional leading 1 for M"
                    )
            if c["fmt"] == "film" and 64 <= addr < 126 and word > 255:
                raise ValueError("Each film row holds eight bits")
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
