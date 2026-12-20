#!/usr/bin/env python3
"""Generate scripts/i8080_timing.csv, the per-opcode machine cycle / T-state table.

Written from the Intel 8080 Microcomputer Systems User's Manual (1975) only:
  * state table, pp. 2-16..2-19 (M1..M5 columns, T1..T5 per cycle) and notes 1-20 on p. 2-20
  * per-instruction "Cycles / States" lines in chapter 4 (pp. 4-3 .. 4-18)
  * status word chart, p. 2-6 (cycle types)
It does not read or depend on any RTL. The 12 undocumented encodings use the
timing of the encoding they execute as (NOP / JMP / RET / CALL), the same
canonical aliasing the functional core uses (spec.md ledger).

Columns: opcode (hex), mnemonic, canonical (hex), cond (condition code 0..7 or '-'),
cycles_taken, t_taken, total_taken, cycles_not_taken, t_not_taken, total_not_taken, source.
Cycle types: M1 MEMR MEMW STACKR STACKW IOR IOW HALT IDLE (INTA replaces M1 for an
interrupt acknowledge fetch). IDLE is a DAD internal cycle: no SYNC, no memory access (note 8).
"""
import sys

REG = ['B', 'C', 'D', 'E', 'H', 'L', 'M', 'A']
RP = ['B', 'D', 'H', 'SP']
RPP = ['B', 'D', 'H', 'PSW']
CC = ['NZ', 'Z', 'NC', 'C', 'PO', 'PE', 'P', 'M']
ALU = ['ADD', 'ADC', 'SUB', 'SBB', 'ANA', 'XRA', 'ORA', 'CMP']
ALUI = ['ADI', 'ACI', 'SUI', 'SBI', 'ANI', 'XRI', 'ORI', 'CPI']
ALIAS = {0x08: 0x00, 0x10: 0x00, 0x18: 0x00, 0x20: 0x00, 0x28: 0x00, 0x30: 0x00,
         0x38: 0x00, 0xCB: 0xC3, 0xD9: 0xC9, 0xDD: 0xCD, 0xED: 0xCD, 0xFD: 0xCD}


def row(op):
    """Return (mnemonic, cond, taken[(type,T)], nottaken[(type,T)], source) for a canonical opcode."""
    hi, lo = op >> 6, op & 7
    d, s = (op >> 3) & 7, op & 7
    S1 = 'p.2-16|p.2-17|ch4'
    S2 = 'p.2-18|p.2-19|ch4'
    if op == 0x76:
        return 'HLT', '-', [('M1', 4), ('HALT', 3)], None, S2 + '|p.2-14|fig2-11'
    if hi == 1:
        if d == 6:
            return 'MOV M,%s' % REG[s], '-', [('M1', 4), ('MEMW', 3)], None, S1
        if s == 6:
            return 'MOV %s,M' % REG[d], '-', [('M1', 4), ('MEMR', 3)], None, S1
        return 'MOV %s,%s' % (REG[d], REG[s]), '-', [('M1', 5)], None, S1
    if hi == 2:
        if s == 6:
            return '%s M' % ALU[d], '-', [('M1', 4), ('MEMR', 3)], None, S1 if d < 4 else S2
        return '%s %s' % (ALU[d], REG[s]), '-', [('M1', 4)], None, S1 if d < 4 else S2
    if hi == 0:
        if lo == 0:
            return 'NOP', '-', [('M1', 4)], None, S2
        if lo == 1 and not (op & 8):
            return 'LXI %s' % RP[op >> 4], '-', [('M1', 4), ('MEMR', 3), ('MEMR', 3)], None, S1
        if lo == 1:
            return 'DAD %s' % RP[op >> 4], '-', [('M1', 4), ('IDLE', 3), ('IDLE', 3)], None, S1
        if lo == 2:
            names = {0x02: 'STAX B', 0x12: 'STAX D', 0x0A: 'LDAX B', 0x1A: 'LDAX D'}
            if op in names:
                t = 'MEMW' if op in (0x02, 0x12) else 'MEMR'
                return names[op], '-', [('M1', 4), (t, 3)], None, S1
            m = {0x22: ('SHLD', ['MEMR', 'MEMR', 'MEMW', 'MEMW']),
                 0x2A: ('LHLD', ['MEMR', 'MEMR', 'MEMR', 'MEMR']),
                 0x32: ('STA', ['MEMR', 'MEMR', 'MEMW']),
                 0x3A: ('LDA', ['MEMR', 'MEMR', 'MEMR'])}[op]
            return m[0], '-', [('M1', 4)] + [(t, 3) for t in m[1]], None, S1
        if lo == 3:
            return ('DCX %s' if op & 8 else 'INX %s') % RP[op >> 4], '-', [('M1', 5)], None, S1
        if lo in (4, 5):
            n = 'INR' if lo == 4 else 'DCR'
            if d == 6:
                return '%s M' % n, '-', [('M1', 4), ('MEMR', 3), ('MEMW', 3)], None, S1
            return '%s %s' % (n, REG[d]), '-', [('M1', 5)], None, S1
        if lo == 6:
            if d == 6:
                return 'MVI M,data', '-', [('M1', 4), ('MEMR', 3), ('MEMW', 3)], None, S1
            return 'MVI %s,data' % REG[d], '-', [('M1', 4), ('MEMR', 3)], None, S1
        names = {0x07: 'RLC', 0x0F: 'RRC', 0x17: 'RAL', 0x1F: 'RAR', 0x27: 'DAA',
                 0x2F: 'CMA', 0x37: 'STC', 0x3F: 'CMC'}
        return names[op], '-', [('M1', 4)], None, S2
    # hi == 3
    if lo == 0:
        return 'R%s' % CC[d], d, [('M1', 5), ('STACKR', 3), ('STACKR', 3)], [('M1', 5)], S2
    if lo == 1:
        if d & 1 == 0:
            return 'POP %s' % RPP[d >> 1], '-', [('M1', 4), ('STACKR', 3), ('STACKR', 3)], None, S2
        names = {1: 'RET', 3: 'PCHL', 5: 'SPHL'}
        if d == 1:
            return 'RET', '-', [('M1', 4), ('STACKR', 3), ('STACKR', 3)], None, S2
        if d == 5:
            return 'PCHL', '-', [('M1', 5)], None, S2
        return 'SPHL', '-', [('M1', 5)], None, S1
    if lo == 2:
        return 'J%s addr' % CC[d], d, [('M1', 4), ('MEMR', 3), ('MEMR', 3)], None, S2
    if lo == 3:
        m = {0: 'JMP addr', 2: 'OUT port', 3: 'IN port', 4: 'XTHL', 5: 'XCHG', 6: 'DI', 7: 'EI'}[d] if d != 1 else None
        if d == 0:
            return m, '-', [('M1', 4), ('MEMR', 3), ('MEMR', 3)], None, S2
        if d == 2:
            return 'OUT port', '-', [('M1', 4), ('MEMR', 3), ('IOW', 3)], None, S2
        if d == 3:
            return 'IN port', '-', [('M1', 4), ('MEMR', 3), ('IOR', 3)], None, S2
        if d == 4:
            return 'XTHL', '-', [('M1', 4), ('STACKR', 3), ('STACKR', 3), ('STACKW', 3), ('STACKW', 5)], None, S2
        if d == 5:
            return 'XCHG', '-', [('M1', 4)], None, S1
        if d == 6:
            return 'DI', '-', [('M1', 4)], None, S2
        if d == 7:
            return 'EI', '-', [('M1', 4)], None, S2
    if lo == 4:
        full = [('M1', 5), ('MEMR', 3), ('MEMR', 3), ('STACKW', 3), ('STACKW', 3)]
        return 'C%s addr' % CC[d], d, full, full[:3], S2
    if lo == 5:
        if d & 1 == 0:
            return 'PUSH %s' % RPP[d >> 1], '-', [('M1', 5), ('STACKW', 3), ('STACKW', 3)], None, S2
        return 'CALL addr', '-', [('M1', 5), ('MEMR', 3), ('MEMR', 3), ('STACKW', 3), ('STACKW', 3)], None, S2
    if lo == 6:
        return ALUI[d] + ' data', '-', [('M1', 4), ('MEMR', 3)], None, S1 if d < 2 else S2
    return 'RST %d' % d, '-', [('M1', 5), ('STACKW', 3), ('STACKW', 3)], None, S2


def fmt(cyc):
    return ':'.join(c for c, _ in cyc), ':'.join(str(t) for _, t in cyc), sum(t for _, t in cyc)


def main(path):
    lines = ['opcode,mnemonic,canonical,cond,cycles_taken,t_taken,total_taken,'
             'cycles_not_taken,t_not_taken,total_not_taken,source']
    for op in range(256):
        canon = ALIAS.get(op, op)
        mn, cond, tk, nt, src = row(canon)
        if op != canon:
            mn = 'alias(%02X)=%s' % (canon, mn.split()[0])
            src = 'ASSUMPTION:alias-of-%02X|' % canon + src
        if nt is None:
            nt = tk
        a, b, c = fmt(tk)
        e, f, g = fmt(nt)
        lines.append('%02X,"%s",%02X,%s,%s,%s,%d,%s,%s,%d,%s' % (op, mn, canon, cond, a, b, c, e, f, g, src))
    open(path, 'w').write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main(sys.argv[1])
