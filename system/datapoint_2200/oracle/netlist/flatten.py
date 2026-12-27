#!/usr/bin/env python3
"""Flatten KiCad netlists of the Version I processor and decoder boards.

Input: a checkout of https://github.com/bread80/Datapoint2200 (no licence file,
so nothing read from it is stored in this repository). Output: a plain list of
TTL packages, one per line: ``REF TYPE pin=net ...``, for ttl_sim.hpp.

    flatten.py <checkout> <output>
"""
import re
import sys
from pathlib import Path

TTL = re.compile(r'^(?:SN)?74\d+$|^75451$')
# Signals that leave one board under one name and enter the other under another.
ALIASES = {'PHASE_CLK': 'PHASE_CLOCK', 'EN_COMP': 'ENABLE_COMP', 'INH_MEM': 'INH_MEMORY',
           '~POR': '~POR_IN'}
# Decoder nets that are really the processor's (joined through the motherboard).
SHARED = {'I1', 'I2', 'I3', 'I4', '~ENABLE_1', '~ENABLE_2', 'STROBE_1', 'STROBE_2', 'STROBE_3',
          'STROBE_4', 'PHI1_REG', 'PHI1_MEM', 'PHI2_MEM', 'DIV64_CLK', 'PHASE_CLOCK', 'ENABLE_COMP',
          'INH_MEMORY', '~POR_IN', 'GND', '+5V'}


def eeschema(path):
    """EESchema 1.1 netlist: ( /id footprint REF VALUE  ( pin net ) ... )"""
    parts, cur = {}, None
    for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
        m = re.match(r'\s*\( /\S+\s+\S+\s+(\S+)\s+(\S+)', line)
        if m:
            cur = m.group(1)
            parts[cur] = (m.group(2), {})
            continue
        m = re.match(r'\s*\(\s*(\S+)\s+(.+?)\s*\)\s*$', line)
        if m and cur:
            parts[cur][1][m.group(1)] = m.group(2)
        elif line.strip() == ')':
            cur = None
    return parts


def sexpr(path):
    """KiCad 5 s-expression netlist."""
    text = path.read_text(encoding='utf-8', errors='replace')
    parts = {m.group(1): (m.group(2), {}) for m in
             re.finditer(r'\(comp \(ref ("[^"]*"|[^\s)]+)\)\s*\(value ("[^"]*"|[^\s)]+)\)', text)}
    for net in re.split(r'\(net \(code \d+\)', text[text.index('(nets'):])[1:]:
        name = re.match(r'\s*\(name ("[^"]*"|[^\s)]*(?:\([^)]*\)[^\s)]*)?)\)', net).group(1).strip('"')
        for ref, pin in re.findall(r'\(node \(ref ([^\s)]+)\) \(pin ([^\s)]+)\)', net):
            parts[ref][1][pin] = name
    return parts


def main():
    root, out = Path(sys.argv[1]), Path(sys.argv[2])
    lines = []
    for prefix, parts in (('P', eeschema(root / 'Processor/Processor.net')),
                          ('D', sexpr(root / 'Decoder/Decoder-Kicad.net'))):
        count = 0
        for ref, (value, pins) in sorted(parts.items()):
            if not TTL.match(value):
                continue
            count += 1
            fields = []
            for pin, net in sorted(pins.items(), key=lambda x: int(x[0])):
                if net == '?':
                    continue
                net = net.replace(' ', '')
                net = ALIASES.get(net, net)
                if prefix == 'D' and net not in SHARED:
                    net = 'D:' + net
                fields.append(f'{pin}={net}')
            lines.append(f'{prefix}.{ref} {value} ' + ' '.join(fields))
        print(f'{prefix}: {count} TTL packages')
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()
