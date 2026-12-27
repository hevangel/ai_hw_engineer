#!/usr/bin/env python3
"""Compare the ports of src/intel_43204.sv with the pads in spec/biu_pins.tsv."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
direction = {"I": "input", "O": "output", "IO": "inout"}
pads, supply = {}, {}
for line in (root / "spec/biu_pins.tsv").read_text().splitlines():
    if line.startswith(("#", "pad\t")) or not line:
        continue
    name, way, frc = line.split("\t")[1:4]
    if name in ("VCC", "VSS", "NC"):
        supply[name] = supply.get(name, 0) + 1
        continue
    # The checker reads outputs that have an FRC report, and BCHK comes back through the
    # bus buffers to it (spec 11.2), so these ports go both ways.
    if way == "O" and (frc != "-" or name == "BCHK"):
        way = "IO"
    # Table 5-5 marks BERLOUT as IO, but gives no use for its input (ledger J44).
    if name == "BERLOUT#":
        way = "O"
    name = name.lower()
    if name.endswith("#"):
        name = name[:-1] + "_n"
    bus = re.fullmatch(r"(acd|macd|ctl|chk)(\d+)", name)
    port, bit = (bus[1], int(bus[2])) if bus else (name, 0)
    entry = pads.setdefault(port, (direction.get(way), set()))
    if entry[0] != direction.get(way) or bit in entry[1]:
        sys.exit(f"FAIL: pad {name}: direction or number disagrees with its bus")
    entry[1].add(bit)

text = (root / "src/intel_43204.sv").read_text()
header = re.search(r"module intel_43204 \((.*?)\);", text, re.S)[1]
header = re.sub(r"//.*", "", header)
ports = {}
for part in header.split(","):
    m = re.fullmatch(r"\s*(input|output|inout)\s+(?:wire\s+|logic\s+)?(?:\[(\d+):0\]\s*)?(\w+)\s*", part)
    if not m:
        sys.exit(f"FAIL: cannot read port '{part.strip()}'")
    ports[m[3]] = (m[1], set(range(int(m[2] or 0) + 1)))

bad = [n for n in sorted(set(pads) | set(ports)) if pads.get(n) != ports.get(n)]
for n in bad:
    print(f"FAIL: {n}: pads {pads.get(n)}, ports {ports.get(n)}")
count = sum(len(bits) for _, bits in ports.values())
total = count + sum(supply.values())
if total != 68:
    bad.append("total")
    print(f"FAIL: {total} pads, not 68")
if bad:
    sys.exit(1)
print(f"PASS: {count} signal pads match the ports; no port for {supply}")
