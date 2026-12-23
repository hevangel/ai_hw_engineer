#!/usr/bin/env python3
"""Consistency checks for the 43204/43205 interconnect tables.

Relations are checked between tables transcribed from different parts of
172487-001 (Appendix A against B and C, D against B and C, chapters 5 and 7
against the pin tables, Appendix F tables against its figure, and the five bus
switching diagrams against each other). Known contradictions are listed here;
a new one, or one that disappears, fails. This checks the transcription and the
manual, not an implementation: none exists.
"""
import csv, itertools, pathlib, re, sys

BIU = pathlib.Path(__file__).resolve().parent.parent / "spec"
MCU = BIU.parent.parent / "intel_43205" / "spec"
errors = []

# Appendix A, pp.A-2, A-3: register name and page of its description.
A1 = """00 Error Report Log B-3;01 Interconnect Device Type B-7;02 Interconnect Device ID B-8;
04 Logical ID B-9;05 Spouse ID B-10;06 State B-11;07 Diagnostic B-14;08 Timeout Duration B-16;
09 Memory Start and End B-17;0A Processor ID B-18;0B Test Detection Data B-19;
0C Interprocessor Communication B-20;0D Interleave B-22;18 Clear Processor Unit Command B-23;
1A Activity B-24;1B Test Detection Command B-25;1C Test Report Command B-26;
1D Bus Interchange Command B-27;1E Detach Command B-28;1F Attach Command B-29"""
A2 = """00 Error Report Log C-3;01 Interconnect Device Type C-7;02 Interconnect Device ID C-10;
05 Spouse ID C-11;06 State C-12;07 Diagnostic C-15;08 Timeout Duration C-17;
09 Memory Start and End C-18;0A Spare Bit Select C-19;0B Array Low-Order Address C-20;
0C Array High-Order Address C-21;0D Array Error Log Low C-22;0E Array Error Log High C-23;
0F Refresh Interval C-25;10 Refresh Interval Decrementer C-26;11 Array Address Size C-27;
12 Refresh Address Decrementer C-28;14 Access Data Low Command C-29;
15 Access Data High Command C-30;16 Access ECC Bits Command C-31;
17 Toggle Normal and Back-up Bus Command C-32;18 Clear Memory Command C-33;
19 Clear Location Command C-34;1B Test Detection Command C-35;1C Test Report Command C-36;
1D Bus Interchange Command C-37;1E Detach Command C-38;1F Attach Command C-39"""
# Table 7-1, p.7-10: which component can generate each type.
T71 = {15: "B", 14: "B", 13: "M", 12: "B", 11: "M", 10: "BM", 9: "BM", 8: "B", 7: "BM",
       6: "M", 5: "M", 4: "BM", 3: "BM", 2: "BM", 1: "BM", 0: "BM"}
T71_KNOWN = {0}          # B-2 says the BIU never reports Toggle. Ledger J4.


def check(ok, msg):
    if not ok:
        errors.append(msg)


def load(path):
    with open(path) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")), delimiter="\t"))


def registers(name, rows, summary, init):
    want = {}
    for item in summary.replace("\n", " ").split(";"):
        a, *mid, page = item.split()
        want[a] = (" ".join(mid), page)
    got = {}
    for r in rows:
        got.setdefault(r["addr"], (r["register"], r["page"]))
        check(int(r["lo"]) <= int(r["hi"]) <= 15, f"{name} {r['addr']} {r['field']}: range")
    check(got == want, f"{name}: Appendix A differs: {set(got.items()) ^ set(want.items())}")
    names = [(r["addr"], r["field"]) for r in rows]
    check(len(names) == len(set(names)), f"{name}: duplicate field")
    for r in rows:
        check(r["register"] == want[r["addr"]][0], f"{name} {r['addr']}: name of {r['field']}")
        # The BIU IPC write format is on the page after the read format.
        page = "B-21" if r["access"] == "WO" else want[r["addr"]][1]
        check(r["page"] == page, f"{name} {r['addr']} {r['field']}: page")
        check((r["field"] == "-") == (r["access"] in ("CR", "CW") and r["init"] == "-"),
              f"{name} {r['addr']}: field name")
    for a in got:
        used = 0
        for r in rows:
            if r["addr"] != a or r["access"] == "WO":     # write format overlays the read format
                continue
            m = (2 << int(r["hi"])) - (1 << int(r["lo"]))
            check(not used & m, f"{name} {a} {r['field']}: overlaps another field")
            used |= m
    # Appendix D sources against the init column of Appendices B and C.
    src = {}
    for i in init:
        for dest in i["destination"].split(";"):
            src.setdefault(dest.split()[0], []).append((i["bus"], int(i["hi"]), int(i["lo"])))
    # ...and the other way: every Appendix D parameter reaches a register or is internal.
    for i in init:
        pins = {(i["bus"], b) for b in range(int(i["lo"]), int(i["hi"]) + 1)}
        for dest in i["destination"].split(";"):
            a = dest.split()[0]
            hit = {n for n, v in ((r["init"], pin_bits(r["init"])) for r in rows if r["addr"] == a)
                   if v & pins}
            check(bool(hit) or a == "internal" or i["name"] == "reserved" and a == "-",
                  f"{name} INIT {i['name']}: {dest.strip()} is not in the register table")
        check((i["name"] == "reserved") == (i["destination"] == "-"), f"{name} INIT {i['name']}")
        internal = {("BIU", "master"), ("BIU", "module ID even parity")}
        check((i["destination"].startswith("internal")) == ((name, i["name"]) in internal),
              f"{name} INIT {i['name']}: destination")
    for r in rows:
        m = re.fullmatch(r"(ACD|MACD|D1|D2)\.?(\d+)(?::(\d+))?", r["init"])
        if not m:
            check(r["init"] in ("kept", "mask", "-") or r["init"].isdigit(),
                  f"{name} {r['addr']} {r['field']}: init {r['init']!r}")
            if r["init"].isdigit():
                check(int(r["init"]) < 2 << (int(r["hi"]) - int(r["lo"])),
                      f"{name} {r['addr']} {r['field']}: init too wide")
            continue
        a, b = int(m[2]), int(m[3] or m[2])
        a, b = max(a, b), min(a, b)
        if r["field"] == "bus state":
            check(a == b, f"{name}: bus state source")
        else:
            check(a - b == int(r["hi"]) - int(r["lo"]), f"{name} {r['field']}: source width")
        if (a, b) != (15, 0):
            check(any(x[0] == m[1] and x[1] >= a and x[2] <= b for x in src.get(r["addr"], [])),
                  f"{name} {r['field']}: Appendix D has no matching source")
    for bus in {i["bus"] for i in init}:
        bits = sorted(b for i in init if i["bus"] == bus
                      for b in range(int(i["lo"]), int(i["hi"]) + 1))
        check(bits == list(range(20 if bus[0] == "D" else 16)), f"{name}: {bus} INIT bits")


def pin_bits(text):
    m = re.fullmatch(r"(ACD|MACD|D1|D2)\.?(\d+)(?::(\d+))?", text)
    if not m:
        return set()
    a, b = sorted((int(m[2]), int(m[3] or m[2])))
    return {(m[1], n) for n in range(a, b + 1)}


def error_types(rows):
    check([int(r["code"]) for r in rows] == list(range(15, -1, -1)), "error codes")
    odd = set()
    for r in rows:
        c = int(r["code"])
        gen = ("B" if r["biu"] != "n/a" else "") + ("M" if r["mcu"] != "n/a" else "")
        if gen != T71[c]:
            odd.add(c)
        # 15-5 are errors, 4 and 0 only log, 3-1 are bus commands; 10 is a passed test.
        fault = c >= 5 and c != 10
        check(r["permanent"].endswith("switch") == (fault and c != 5), f"{r['name']}: permanent action")
        want = "always permanent" if c == 13 else "retry+stage" if c in (5, 6) else "retry"
        check((r["transient"] == want) if fault else "retry" not in r["transient"],
              f"{r['name']}: transient action")
        cmd = c <= 4 or c == 10
        check(all(r[k] == "n/a" or (r[k] == "command") == cmd for k in ("biu", "mcu")),
              f"{r['name']}: command or detected error")
        check(cmd or c == 7 or "module" not in r["biu"] + r["mcu"] or c == 9, f"{r['name']}: cause")
        if r["permanent"].endswith("switch"):
            check(r["permanent"] == r["area"] + " switch", f"{r['name']}: action and area")
    check(odd == T71_KNOWN, f"Tables 7-1 and B-2/C-2 differ on {odd}")


def figure_f1(kind, seq, first):
    """Figure F-1, p.F-8: control code sequences of each message."""
    if kind == "request":
        return re.fullmatch(r"(1)*01", "".join({"001": "1", "000": "0"}[c] for c in seq))
    if kind == "reply" and seq[0] == "110":
        return seq == ["110", "111"] and first in (0xFFFF, 0xFFFE, 0xFFFC)
    if kind == "reply":
        s = " ".join(seq)
        return re.fullmatch(r"(011 )*010 (011|101)", s) or s == "010 111"
    return seq == ["100", "111"] and (first == 0xFFFF or first < 256)


def messages(rows):
    ops = {}
    check(sorted((r["class"], r["word0"][:7]) for r in rows if r["class"] == "request")
          == [("request", p) for p in ("0000LLL", "0001LLL", "0010LLL", "0011LLL", "0100000",
                                       "0101000", "1010LLL")], "request opcodes")
    for r in rows:
        first = int(re.sub("[A-Z]", "0", r["word0"]), 2)
        shape = {"request": r"[01]{4}(L{4}|000B)A{8}", "reply": r"D{16}|1{14}(00|10|11)",
                 "notification": r"0{8}P{8}|1{16}"}[r["class"]]
        check(re.fullmatch(shape, r["word0"]) and (r["word0"][0] == "D") == (r["ctl"][:3] != "110"
              and r["class"] == "reply"), f"{r['name']}: first word")
        check(len(r["word0"]) == 16, f"{r['name']}: word width")
        for n in range(4) if "*" in r["ctl"] else [0]:
            seq = re.sub(r"\((\d+)\)\*", " ".join([r"\1"] * n), r["ctl"]).split()
            check(figure_f1(r["class"], seq, first), f"{r['name']}: not in Figure F-1: {seq}")
        check(r["depth"] == {"request": "+1", "reply": "-1", "notification": "0"}[r["class"]],
              f"{r['name']}: pipeline depth")
        if r["class"] == "request":
            op = r["word0"][:8]
            pat = re.sub("[LB]", ".", op)
            for o, n in ops.items():
                check(not all(x == y or "." in (x, y) for x, y in zip(o, pat)),
                      f"{r['name']}: opcode overlaps {n}")
            ops[pat] = r["name"]
    check([r["name"] for r in rows if r["source"] == "PAT"] == ["Force Bad ECC"],
          "only Force Bad ECC may rest on the patent alone")


def parity():
    """p.5-13 and DS p.17: the undriven bus (all ones) must be valid parity."""
    macd, ctl, chk = [1] * 16, [1] * 3, [1] * 2
    check((sum(macd[1::2]) + ctl[1] + chk[1]) % 2 == 0, "idle odd-signal parity")
    check((sum(macd[0::2]) + ctl[2] + ctl[0] + chk[0]) % 2 == 1, "idle even-signal parity")


def expand(order):
    out = []
    for part in order.split(","):
        a, b = (int(x) for x in (part.split("-") * 2)[:2])
        out += range(a, b - 1, -1)
    return out


def interleave(rows):
    for r in rows:
        if r["order"] == "-":
            check(r["mask"] == "100", "reserved interleave mask")
            continue
        o = expand(r["order"])
        kind = {"00": "1-way", "01": "2-way, 64-byte", "10": "2-way, 128-byte", "11": "4-way, 64-byte"}
        check(r["bus_interleave"] == kind[r["mask"][1:]], f"interleave {r['mask']}: name (p.6-14)")
        check(sorted(o) == list(range(24)), f"interleave {r['mask']}: not a permutation")
        top = [b for b in (8, 7, 6) if r["mask"][2 - (b - 6)] == "1"]
        check(o[:len(top)] == top, f"interleave {r['mask']}: moved bits do not match the mask")
        check(o[len(top):] == sorted(o[len(top):], reverse=True), f"interleave {r['mask']}: rest reordered")


EVENTS = ("AN", "AB", "DN", "DB", "I")
SWAP = {"AN": "AB", "AB": "AN"}
# In the back-up bus's own view EN/EB trade places with BEN/BEB, and normal and
# back-up trade places in every event.
PARTNER = {"AN": "AB", "AB": "AN", "DN": "DB", "DB": "DN", "I": "I"}
# Figure 6-2: DN from 1000 leads to 0000, and with RED also to 0011. Ledger J3.
AMBIGUOUS = {("6-2", "1000", "DN")}


# Two-way diagrams 6-2 and F-4 against F-2. Ledger J1 and J3.
KNOWN_DIFF = {(f, s, "I") for f in ("6-2", "F-4") for s in ("1010", "0101")} \
    | {(f, "0101", e) for f in ("6-2", "F-4") for e in ("DN", "DB")} \
    | {(f, "0000", "AB") for f in ("6-2", "F-4")} \
    | {("F-4", "1010", "DN"), ("F-4", "1010", "DB"), ("6-2", "1000", "DN")}


# Figure 7 of US 4,503,535 (P-7), four-way only. Its codes are those of the manual's
# figures. Four arrows differ from F-2 and are read as drawing errors. Ledger J3.
AMBIGUOUS |= {("P-7", "0000", "AN"), ("P-7", "0101", "DB")}
KNOWN_DIFF |= {("P-7", "0000", "AN"), ("P-7", "0101", "DN"), ("P-7", "0101", "DB"),
               ("P-7", "0011", "DN"), ("P-7", "0011", "DB"), ("P-7", "1100", "DN")}


def machine(rows, fig, four, red, spare):
    table = {}
    for r in rows:
        if r["figure"] != fig:
            continue
        event, *cond = r["condition"].split(" & ")
        if fig in ("F-2", "F-4"):
            event = SWAP.get(event, event)          # to the "attach THAT bus" meaning
        env = {"4WAY": four, "RED": red, "SPARE": spare}
        ok = all(any(env[t.lstrip("!")] != t.startswith("!") for t in c.strip("()").split(" | "))
                 for c in cond)
        if ok:
            table.setdefault((r["from"], event), set()).add(r["to"])
    return table


def transitions(states, rows):
    codes = {s["figure"] for s in states}
    check([(s["state"], s["register"]) for s in states] == list(zip("0123456", (
        "0000", "0001", "0100", "0101", "1010", "1100", "0011"))), "state numbers")
    for s in states:
        # A node works on its back-up bus when its own normal address range is off.
        check(s["operates_on"] == ("none" if s["register"] == "0000" else
              "normal" if s["figure"][0] == "1" else "back-up"), f"state {s['state']}: bus used")
        check(s["figure"] == s["register"][::-1], f"state {s['state']}: figure code is not reversed")
    for r in rows:
        check({r["from"], r["to"]} <= codes, f"{r['figure']}: unknown state")
    amb, diff = set(), set()
    for fig in ("F-2", "6-1", "F-3", "6-2", "F-4", "P-7"):
        for four, red, spare in itertools.product((False, True), repeat=3):
            if fig in ("6-1", "F-3", "P-7") and not four or fig in ("6-2", "F-4") and four:
                continue
            if fig == "F-4" and not red:
                continue
            t, ref = machine(rows, fig, four, red, spare), machine(rows, "F-2", four, red, spare)
            amb |= {(fig, *k) for k, v in t.items() if len(v) > 1}
            for k in set(t) | set(ref):
                if t.get(k) != ref.get(k):
                    diff.add((fig, *k))
    check(amb == AMBIGUOUS, f"ambiguous transitions: {amb ^ AMBIGUOUS}")
    odd = {(r["from"], r["to"], r["condition"]) for r in rows if r["figure"] == "P-7"} - {
        (a, b, e) for (a, e), v in machine(rows, "F-2", True, True, False).items() for b in v}
    check(odd == {("0000", "1100", "AN"), ("0011", "0000", "DN"), ("0101", "0011", "DB")},
          f"US 4,503,535 Figure 7: odd arrows {odd}")
    check(diff == KNOWN_DIFF, f"differences from F-2: {diff ^ KNOWN_DIFF}")
    # The two BIU groups of a bus pair must agree about each other. As printed,
    # F-2 fails for attach from null with RED; with RED for RED/ it holds. Ledger J1.
    check(disagree(codes, rows) == {("0000", "AN"), ("0000", "AB")}, "bus pair, as printed")
    adopted = [dict(r) for r in rows]
    for r in adopted:
        if (r["figure"], r["from"], r["to"]) == ("F-2", "0000", "0010"):
            r["condition"] = "AN & (4WAY | RED)"
    check(not disagree(codes, adopted), f"bus pair, adopted: {disagree(codes, adopted)}")
    # The adopted table in spec section 7.
    text = (BIU / "spec.md").read_text().split("| **Four-way** |")[1].split("\n\n")[0]
    for four, part in zip((True, False), text.split("| **Not four-way")):
        for spare in (False, True):
            table = {k: v.pop() for k, v in machine(adopted, "F-2", four, True, spare).items()}
            got = {}
            for line in re.findall(r"^\| ([01]{4}) .*?\|(.*)\|$", part, re.M):
                for e, cell in zip(EVENTS, line[1].split("|")):
                    to = re.findall(r"[01]{4}", cell)
                    if to:
                        got[line[0], e] = to[-1 if spare else 0]
            check(got == table, f"spec section 7: {set(got.items()) ^ set(table.items())}")
    # Without RED or four-way interleaving there is no pair: only 0000 and 1000 occur.
    seen, table = {"0000"}, machine(adopted, "F-2", False, False, False)
    for _ in codes:
        seen |= {t for (s, _e), v in table.items() if s in seen for t in v}
    check(seen == {"0000", "1000"}, f"unpaired bus reaches {seen}")


def disagree(codes, rows):
    bad = set()
    for four, red, spare in itertools.product((False, True), repeat=3):
        if not (four or red):
            continue
        a, b = machine(rows, "F-2", four, red, spare), machine(rows, "F-2", four, red, not spare)
        for s, e in itertools.product(codes, EVENTS):
            other = s[2:] + s[:2]
            want = {t[2:] + t[:2] for t in a.get((s, e), {s})}
            if b.get((other, PARTNER[e]), {other}) != want:
                bad.add((s, e))
    return bad


def ecc(rows):
    col = {r["bit"]: int(r["syndrome"], 16) for r in rows}
    want = {f"D{i}" for i in range(32)} | {f"A{i}" for i in range(20)} | {f"E{i}" for i in range(7)}
    check(set(col) == want | {"FBE"} and len(rows) == 60, "ECC bits listed")
    check(len(set(col.values())) == 60, "ECC syndromes are not distinct")
    check(all(bin(v).count("1") % 2 for v in col.values()), "ECC syndrome of even weight")
    # The published columns are regular: the low three bits are the bit number mod 8,
    # with a separate series for multiples of 8. A copying error would break this.
    low = {"D0": 1, "D8": 2, "D16": 3, "D24": 4, "A0": 5, "A8": 6, "A16": 0, "A17": 0, "A18": 0, "A19": 0}
    for b in want - {f"E{i}" for i in range(7)}:
        check(col[b] % 8 == low.get(b, int(b[1:]) % 8), f"ECC column of {b} breaks the pattern")
    check(all(col[f"E{i}"] == 1 << i for i in range(7)) and col["FBE"] == 0x7F, "check bit columns")


def slad(rows):
    for r in rows:
        m = [int(x) for x in r["slad19_to_0"].split()]
        check(sorted(m) == list(range(20)), f"SLAD map {r['tt']}: not a permutation")
        depth = {"00": 18, "01": 16, "10": 14}[r["tt"]]     # word bits inside one chip
        # Row and column bits of the chip sit together, columns directly above rows.
        half = depth // 2
        s = m[::-1]
        check(s[:half] == list(range(half)) and s[9:9 + half] == list(range(half, depth)),
              f"SLAD map {r['tt']}: row or column bits")
    # p.C-8: mapped quarter = address XOR NOT type, so the bad quarter lands on 11.
    printed = {3: (0, 1, 2, 3), 2: (1, 0, 3, 2), 1: (2, 3, 0, 1), 0: (3, 2, 1, 0)}
    for a, line in printed.items():
        for pp, v in enumerate(line):
            check(v == a ^ pp ^ 3, "partial RAM map")
    check(all(printed[3][pp] == pp for pp in range(4)), "bad quarter is not at 11")


def arbitrate(ids):
    """Binary arbitration inside one time-order slot, US 4,473,880. RQ#/CONT# show the
    requests of the previous cycle. Returns [(logical ID, grant cycle)]."""
    grants, left, cycle = [], list(ids), 1
    while left:
        state, seen, bit = {i: "A" for i in left}, len(left), 5     # idle cycle: all request
        while True:
            cycle += 1
            if seen == 1:
                win = next(i for i in left if state[i] == "A")
                grants.append((win, cycle))
                left.remove(win)
                cycle += 1                                          # losers request again
                break
            if bit < 0:
                raise ValueError("equal logical IDs")
            contend = "A" if seen else "H"                          # none: standoff, holders resume
            for i in left:
                if state[i] == contend:
                    state[i] = "H" if i >> bit & 1 else "A"
                elif state[i] == "H":
                    state[i] = "L"
            seen, bit = sum(v == "A" for v in state.values()), bit - 1
    return grants


def arbitration():
    # The patent's worked example: grants to modules 5 1 2 4 3 in these cycles.
    got = arbitrate([0b001000, 0b010000, 0b100000, 0b011000, 0b000100])
    check(got == [(4, 5), (8, 9), (16, 14), (24, 17), (32, 19)], f"arbitration example: {got}")
    # The result is always ascending logical ID.
    for a, b, c in itertools.combinations(range(64), 3):
        check([g[0] for g in arbitrate([c, a, b])] == [a, b, c], f"arbitration {a} {b} {c}")


def pins(name, rows):
    check([int(r["pad"]) for r in rows] == list(range(1, 69)), f"{name}: pads")
    sig = [r["signal"] for r in rows if r["signal"] not in ("VCC", "VSS", "NC")]
    check(len(sig) == len(set(sig)), f"{name}: duplicate signal")
    check([r["signal"] for r in rows].count("VCC") == 3
          and [r["signal"] for r in rows].count("VSS") == 3, f"{name}: supplies")
    bus = {f"MACD{i}" for i in range(16)} | {"CTL0", "CTL1", "CTL2", "CHK0", "CHK1"}
    local = {f"ACD{i}" for i in range(16)} if name == "43204" else {f"SLAD{i}" for i in range(20)}
    check(bus | local <= set(sig), f"{name}: bus signals")


def recovery_patent(rows):
    """US 4,503,535 col. text on Figure 5: conditions I and II and the 111 path, against
    the areas of Table 7-2. Unsafe Module (13) is in condition II without a comparison."""
    fig5 = {"bus": {0b1111, 0b1000, 0b1100}, "module": {0b1110, 0b1001, 0b0110, 0b1101},
            "bus+module": {0b0111, 0b1011}}
    for area, codes in fig5.items():
        got = {int(r["code"]) for r in rows if r["permanent"] == area + " switch"}
        check(got == codes, f"US 4,503,535 Figure 5: {area} errors {got ^ codes}")


def access_word(rows):
    fields = {}
    for r in rows:
        fields.setdefault((int(r["hi"]), int(r["lo"]), r["field"], r["when"]), []).append(r)
    bits = sorted(b for h, l in {k[:2] for k in fields} for b in range(l, h + 1))
    check(bits == list(range(16)), "access word: bits")
    for (h, l, name, when), rs in fields.items():
        if name.startswith("address"):
            continue
        check([r["code"] for r in rs] == [format(i, f"0{h - l + 1}b") for i in range(2 << (h - l))],
              f"access word: codes of {name} {when}")
    check({k[3] for k in fields if k[2] == "modifier"} == {"0", "1"}, "access word: modifier")
    for r in rows:
        if r["field"] == "length":
            # A request holds 1 to 16 bytes [F-3], so a longer access cannot be carried.
            check(r["use"] == ("accept" if int(r["meaning"]) <= 16 else "no answer"), f"length {r['meaning']}: use")
        if r["field"] != "length":
            want = "accept" if r["field"] != "modifier" or r["meaning"].startswith("interconnect") \
                else "ignored" if r["when"] == "0" else "no answer"
            check(r["use"] == want, f"{r['field']} {r['code']}: use")
    check([int(r["meaning"]) for r in rows if r["field"] == "length"] == LENGTHS + [32], "lengths")


LENGTHS = [1, 2, 4, 6, 8, 10, 16]
# 171873-001 Figures 12 to 17: states, PRQ level and ICS meaning as drawn, and the
# marked length in clocks (start index, count). "x": ICS has no significance.
FIGURES = {
    12: ("Ti T1 T2 T3 Tv Ti T1 T2", "01000010", "IIISEIII", (1, 5)),
    13: ("Tv T1 T2 T3 Tvo T2 T3", "0100100", "IIISEIS", (1, 3)),     # Tv: see KNOWN_TV
    14: ("Ti T1 T2 T3 Tw T3 Tv Ti", "01000000", "IIISSSEI", None),
    15: ("Tv T1 T2 T3 Tv Ti T1", "0100001", "IIISEII", (1, 5)),
    16: ("Tv T1 T2 Tw T3 Tv Ti", "0100000", "IIISSEI", (1, 6)),
    17: ("Ti T1 T2 T1 T2 T3 Tv Ti", "01110000", "IIIxISEI", (1, 2)),
}
# The leading Tv of Figures 13, 15 and 16 is labelled IPC; Table 2 says error. Ledger J23.
KNOWN_TV = {(13, 0), (15, 0), (16, 0)}


def processor_bus(rows):
    step = {(r["from"], r["to"]) for r in rows}
    check(len(step) == len(rows), "processor bus: duplicate transition")
    states = {a for a, _ in step}
    check(states == {b for _, b in step} == {"Ti", "T1", "T2", "T3", "Tw", "Tv", "Tvo"}, "bus states")
    prq = {}
    for r in rows:
        prq.setdefault(r["from"], set()).add(r["prq"])
        check(r["from"] != "T2" or (r["prq"] == "1") == r["condition"].startswith("cancelled"),
              "processor bus: cancel")
        # The cycle after T2, T3 or Tw waits or transfers as ICS says; nothing else reads ICS.
        level = {"Tw": "low", "T3": "high"}.get(r["to"], "")
        check(re.findall("ICS (low|high)", r["condition"]) == [level] * bool(level),
              f"processor bus: {r['from']} to {r['to']}")
    for a in states:
        c = [r["condition"] for r in rows if r["from"] == a]
        check(len(set(c)) == len(c) and ("always" in c) <= (len(c) == 1), f"exits of {a}")
    check({s for s, v in prq.items() if v == {"0", "1"}} == {"T2"}, "PRQ is ambiguous outside T2")
    ics = {(r["from"], r["ics"]) for r in rows}
    check(len(ics) == len(states), "ICS has two meanings in one state")
    mark, seen, odd = dict(ics), set(), set()
    for fig, (names, p, i, span) in FIGURES.items():
        names = names.split()
        check(len(names) == len(p) == len(i), f"Figure {fig}: columns")
        cancelled = False
        for n, s in enumerate(names):
            check(p[n] in prq[s], f"Figure {fig}, cycle {n}: PRQ in {s}")
            want = "x" if cancelled else mark[s][0].upper()
            if i[n] != want:
                odd.add((fig, n))
            cancelled = s == "T2" and p[n] == "1"
            if n:
                check((names[n - 1], s) in step, f"Figure {fig}: {names[n - 1]} to {s}")
                seen.add((names[n - 1], s))
        if span:
            a, n = span
            check(names[a] == "T1" and names[a + n:a + n + 1] in (["T1"], ["Tvo"], []),
                  f"Figure {fig}: marked cycle")
    check(odd == KNOWN_TV, f"ICS labels that differ from Table 2: {odd ^ KNOWN_TV}")
    # Never drawn in Figures 12 to 17, so known from Figure 11 alone.
    check(step - seen == {("Ti", "Ti"), ("T3", "T3"), ("Tw", "Tw"), ("T2", "Ti")},
          f"transitions not in a timing figure: {step - seen}")


def share(offset, length, block):
    """Spec section 2.3: first and end transfer of the low and high BIU."""
    n = block - offset                      # bytes below the boundary
    return n, (0, (n + 1) // 2), (n // 2, (length + 1) // 2)


def split():
    """The rule of section 2.3 against the description on DS p.14, for every access."""
    for block in (64, 128):
        for offset, length in itertools.product(range(block), LENGTHS):
            if offset + length <= block:
                continue
            n, low, high = share(offset, length, block)
            lanes = {}
            for t in range((length + 1) // 2):
                for lane in (0, 1):
                    byte = 2 * t + lane                 # packed: J10
                    if byte < length:
                        lanes[byte] = (t, lane, offset + byte >= block)
            for who, (a, b) in ((False, low), (True, high)):
                got = {t for t, _, h in lanes.values() if h == who}
                check(got == set(range(a, b)), f"split at {offset}, {length} bytes")
            shared = set(range(*low)) & set(range(*high))
            check(len(shared) == offset % 2, f"split at {offset}: shared transfers {shared}")
            if shared:                                  # "last byte on ACD7..0, first on ACD15..8"
                check(lanes[n - 1][1:] == (0, False) and lanes[n][1:] == (1, True),
                      f"split at {offset}: lanes")
    text = (BIU / "spec.md").read_text().split("### 2.3")[1].split("## 3.")[0]
    lines = re.findall(r"^\| (\d+) \| (\d+) \| (\d+) \| (\d+) \| (\d+) to (\d+) \| (\d+) to (\d+) \|$",
                       text, re.M)
    check(len(lines) == 5, f"section 2.3: {len(lines)} example rows")
    for row in lines:
        o, length, lo, hi, *r = map(int, row)
        n, (a, b), (c, d) = share(o, length, 64)
        check((lo, hi, r) == (n, length - n, [a, b - 1, c, d - 1]), f"section 2.3: row {row}")


def pin_timing(pins):
    """Section 11.2 names every signal pad once as an input and once as an output, as its
    direction in the pad table allows."""
    text = (BIU / "spec.md").read_text().split("### 11.2")[1].split("\n## ")[0]
    got = {"in": [], "out": []}
    for sig, way in re.findall(r"^\| ([^|]+?) \| (in|out)[^|]* \|", text, re.M):
        got[way] += [x.strip().replace("/", "#") for x in sig.split(",")]
    # Pads that ICA lists as outputs but DS draws as sampled too: FRC and the buffer check.
    want = {"in": {"NREQOUT", "RQOUT", "BCHK"}, "out": set()}
    for r in pins:
        name = re.sub(r"\d+$", "", r["signal"]) if re.match(r"(ACD|MACD|CTL|CHK)\d", r["signal"]) \
            else r["signal"]
        if name.startswith(("VCC", "VSS", "CLK", "INIT")):
            continue
        for k, way in (("I", "in"), ("O", "out")):
            if k in r["dir"]:
                want[way].add(name)
    for way in got:
        check(len(got[way]) == len(set(got[way])), f"section 11.2: {way} signal listed twice")
        check(set(got[way]) == want[way], f"section 11.2 {way}: {set(got[way]) ^ want[way]}")


def main():
    biu, mcu = load(BIU / "biu_registers.tsv"), load(MCU / "mcu_registers.tsv")
    registers("BIU", biu, A1, load(BIU / "biu_init.tsv"))
    registers("MCU", mcu, A2, load(MCU / "mcu_init.tsv"))
    error_types(load(BIU / "ic_error_types.tsv"))
    messages(load(BIU / "ic_bus_messages.tsv"))
    parity()
    arbitration()
    interleave(load(BIU / "ic_interleave.tsv"))
    transitions(load(BIU / "ic_bus_states.tsv"), load(BIU / "ic_bus_transitions.tsv"))
    recovery_patent(load(BIU / "ic_error_types.tsv"))
    access_word(load(BIU / "biu_acd_access.tsv"))
    processor_bus(load(BIU / "biu_acd_states.tsv"))
    split()
    pin_timing(load(BIU / "biu_pins.tsv"))
    ecc(load(MCU / "mcu_ecc.tsv"))
    slad(load(MCU / "mcu_slad_map.tsv"))
    pb, pm = load(BIU / "biu_pins.tsv"), load(MCU / "mcu_pins.tsv")
    pins("43204", pb)
    pins("43205", pm)
    check({r["pad"] for r in pb if r["signal"] == dict((q["pad"], q["signal"]) for q in pm)[r["pad"]]}
          >= {str(i) for i in range(8, 44)}, "pads 8-43 are not common to both chips")
    ri = next(int(r["init"]) for r in mcu if r["field"] == "refresh interval")
    check(ri * 128 * 200 == 1971200, "refresh interval is not 1.9712 ms at 5 MHz")    # p.C-25, ns
    for e in errors:
        print("ERROR:", e)
    print(f"{len(biu)} BIU and {len(mcu)} MCU register fields, 6 bus diagrams: {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
