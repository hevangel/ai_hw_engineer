#!/usr/bin/env python3
"""Assemble the microprogram into src/intel_43201_rom.sv.

gen_microcode.py          write the ROM
gen_microcode.py --check  only compare it with the source

Both follow every path from every entry first: each word is a microinstruction, the path ends
with END or FAULT AL, no more than CALL_DEPTH calls are open, no path returns without a call,
a loop is possible only through a conditional branch, and no word is left over.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gdp_encoder as enc                              # noqa: E402
import gdp_uasm as uasm                                # noqa: E402
from gen_decode_tables import operator_numbers         # noqa: E402

SOURCES = ["fault.uc", "branch.uc", "data.uc", "float.uc", "object.uc", "context.uc", "storage.uc", "create.uc", "process.uc", "port.uc"]     # fault.uc first: the sequencer covers assume its page
# Started by the sequencer itself; TRACE_x instead of TRACE before operator x
ROUTINES = ["FAULT", "TRACE_RET", "TRACE_RET_FAULT", "TRACE", "TIMEOUT"]
OUT = os.path.join(HERE, "..", "src", "intel_43201_rom.sv")
CALL_DEPTH = 4
KIND = {"read": 0, "write": 1, "modify": 2, "late": 3}
# Microinstructions that the 43202 carries out so far; the others stop it (chip_interface.md)
BUILT = {"NOP", "RET", "END", "ENDNT", "STOP", "FAULT", "JMP", "CALL", "BC", "LIT", "LIT16", "LITH", "MOV", "ADD",
         "SUB", "AND", "OR", "XOR", "BIC", "TEQ", "TLTU", "TZ", "TBIT", "EXT", "INS", "LD", "ST", "LDL", "STU",
         "LDX", "STX", "LDLX", "STUX", "LDDAI", "SEL", "RES", "LVL", "LVLB", "SLVL", "DLEN", "COP", "ODR", "MOVS", "CLR",
         "FLUSH", "WAIT", "GET", "PUT", "PUTR", "GETL", "PUTU", "PUTUR", "PUSH", "RESI", "PHYS", "PHYSI", "GETR", "TOPR", "DATA", "RDS", "WRS"}
# Special registers: SP, IP, DAI, both statuses, fault information, TARGET, NEXT_IP, the fault data area's, QUIET, new context
READABLE, WRITABLE = {0, 1, 2, 3, 4, 8, 9, 10, 11, 12, 14, 15, 16, 17, 18, 19}, {0, 1, 2, 3, 4, 8, 11, 12, 20, 21, 22, 23}
PARTS = {0, 1, 2, 3}                                   # DP, AP, SLOT and interconnect


def follow(asm, rom, name, start, seen):
    """Every path from an entry."""
    errors, todo, been, straight = [], [(start, (), frozenset())], set(), None
    while todo:
        at, calls, straight = todo.pop()
        if at in straight:
            errors.append(f"{name}: loop without a condition at {at:03x}")
            continue
        if (at, calls) in been:
            continue
        been.add((at, calls))
        if at >= len(rom):
            errors.append(f"{name}: runs out of the ROM")
            continue
        op, f, words = asm.decode(rom, at)
        seen.update(range(at, at + words))
        straight = straight | {at}
        if op not in BUILT:
            errors.append(f"{name}: {op} at {at:03x} is not built yet")
        if op == "RDS" and f["p"] not in READABLE or op == "WRS" and f["p"] not in WRITABLE:
            errors.append(f"{name}: special register {f['p']} at {at:03x} is not built yet")
        if op[:2] in ("LD", "ST") and "p" in f and f["p"] not in PARTS or op == "RES" and f["f"] or op == "FLUSH" and not 0 < f["m"] < 8:
            errors.append(f"{name}: {op} at {at:03x} uses something that is not built yet")
        if op == "STOP":
            pass
        elif op in ("END", "ENDNT"):
            if calls:
                errors.append(f"{name}: END inside a subroutine")
        elif op == "RET":
            if calls:
                todo.append((calls[-1], calls[:-1], straight))
            else:
                errors.append(f"{name}: RET without CALL")
        elif op == "CALL":
            if len(calls) == CALL_DEPTH:
                errors.append(f"{name}: more than {CALL_DEPTH} calls")
            else:
                todo.append((f["a"], (*calls, at + 1), straight))
        elif op == "JMP":
            todo.append((f["a"], calls, straight))
        elif op == "FAULT" and f["c"] == 0:
            pass
        elif op == "BC":
            o = f["o"] - (f["o"] >> 7 << 8)
            if f["c"]:
                todo.append((at + 1, calls, frozenset()))
            todo.append((at + 1 + o, calls, frozenset() if f["c"] else straight))
        else:
            todo.append((at + words, calls, straight))
    return errors


def build():
    asm, text = uasm.Assembler(), ""
    for source in SOURCES:
        with open(os.path.join(HERE, "..", "microcode", source)) as f:
            text += f.read() + "\n"
    rom, entries, listing, _ = asm.assemble(text)
    rows = {r["mnemonic"]: r for r in enc.load()}
    numbers, _ = operator_numbers()
    errors, seen, table = [], set(), {}
    for name, (at, page) in entries.items():
        row, attributes = rows[name], asm.attributes[name]
        errors += follow(asm, rom, name, at, seen)
        if row["page"] != page:
            errors.append(f"{name}: page {page}, opcode table {row['page']}")
        kinds = [KIND[a] for a in attributes if a in KIND]
        value = (at, kinds[0] if kinds else 1, "flow" in attributes, "TRACE_" + name if "TRACE_" + name in asm.routines else "TRACE")
        n = numbers[row["class"], row["opcode"]]
        if len(kinds) > 1 or table.setdefault(n, (value, []))[0] != value:
            errors.append(f"{name}: two meanings of one opcode")
        table[n][1].append(name)
    if list(asm.routines) != ROUTINES:
        errors.append(f"routines {list(asm.routines)}, expected {ROUTINES}")
    for name, at in asm.routines.items():
        errors += follow(asm, rom, name, at, seen)
    errors += [f"word {k:03x} is never used" for k in range(len(rom)) if k not in seen]
    return asm, rom, listing, table, errors


def module():
    asm, rom, listing, table, errors = build()
    out = [f'''// iAPX 43201 microprogram (combinational): the ROM and the entry of each operator.
// Generated by scripts/gen_microcode.py from {", ".join("microcode/" + s for s in SOURCES)}.
// Do not edit. {len(rom)} of 4096 words are used.
module intel_43201_rom (
    input  logic [7:0]  operator_i,        // number from intel_43201_tables
    output logic        known_o,           // it has a routine
    output logic        flow_o,            // it can replace the instruction pointer
    output logic [1:0]  kind_o,            // use of its last operand: 0 read, 1 write, 2 both,
                                           // 3 write, but the routine changes the stack first
    output logic [11:0] entry_o,
    output logic [11:0] fault_o,           // routines that the sequencer starts itself: after a fault,
    output logic [11:0] trace_o,           // before this instruction
    output logic [11:0] timeout_o,         // when the service period has ended

    input  logic [11:0] addr_i,
    output logic [15:0] word_o             // 0 = NOP where the ROM is empty
);
    assign fault_o = 12'h{asm.routines["FAULT"]:03x};
    assign timeout_o = 12'h{asm.routines["TIMEOUT"]:03x};

    always_comb begin
        unique case (operator_i)''']
    for n, ((at, kind, flow, trace), names) in sorted(table.items()):
        out.append(f"            8'd{n}: {{known_o, flow_o, kind_o, entry_o, trace_o}} = {{1'b1, 1'b{int(flow)}, 2'd{kind}, "
                   f"12'h{at:03x}, 12'h{asm.routines[trace]:03x}}}; // {' '.join(names)}")
    out.append(f"            default: {{known_o, flow_o, kind_o, entry_o, trace_o}} = {{16'd0, 12'h{asm.routines['TRACE']:03x}}};")
    out.append('''        endcase

        unique case (addr_i)''')
    for at, words, name, args in listing:
        out.append(f"            12'h{at:03x}: word_o = 16'h{words[0]:04x}; // {' '.join([name, *args])}")
        out += [f"            12'h{at + k:03x}: word_o = 16'h{w:04x};" for k, w in enumerate(words) if k]
    out.append('''            default: word_o = 16'h0000;
        endcase
    end

endmodule
''')
    return "\n".join(out), errors, len(rom), sum(len(v[1]) for v in table.values()), len(table)


def main():
    text, errors, words, names, opcodes = module()
    for e in errors:
        print("ERROR", e)
    if errors:
        return 1
    print(f"microprogram: {words} words, {names} operators, {opcodes} opcodes, every path ends")
    if "--check" in sys.argv:
        with open(OUT) as f:
            same = f.read() == text
        print("intel_43201_rom.sv agrees with it" if same else "ERROR intel_43201_rom.sv is out of date")
        return not same
    with open(OUT, "w") as f:
        f.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
