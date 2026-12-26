#!/usr/bin/env python3
"""Prove every PDP-1 instruction (formal/pdp1_isa_props.sv) on the real
microcode, Am2910 and Am2901 slices.

Bounded model checking from reset to past the end of the longest instruction
of each opcode group, so the bound covers the whole property. Three kinds of
job run in parallel:

  prove   no counterexample may exist
  cover   the state must be reachable (the proof is not vacuous)
  mutant  one deliberate fault in a copy of the RTL must be caught

Needs yosys and yosys-abc. sby is not used: its ABC engine fails on the
witness map that Yosys 0.33 writes.
Usage: run_formal.py [job ...]      (default: all jobs)
"""
import concurrent.futures as cf
import collections, os, pathlib, re, subprocess, sys, time

S = pathlib.Path(__file__).resolve().parents[1]
ROOT = S.parents[1]
AMD = ROOT / "design/amd_am29xx"
SRC = {"pdp1_uc.sv": S / "src/microcode/pdp1_uc.sv", "amd_am2901_alu.sv": AMD / "amd_am2901/src/amd_am2901_alu.sv",
       "amd_am2901.sv": AMD / "amd_am2901/src/amd_am2901.sv", "amd_am2910.sv": AMD / "amd_am2910/src/amd_am2910.sv",
       "pdp1_datapath.sv": S / "src/pdp1_datapath.sv", "pdp1_microseq.sv": S / "src/pdp1_microseq.sv",
       "pdp1_am29xx.sv": S / "src/pdp1_am29xx.sv", "pdp1_stubs.sv": S / "formal/pdp1_stubs.sv",
       "pdp1_isa_props.sv": S / "formal/pdp1_isa_props.sv"}
INC = {"pdp1_defs.svh": S / "src/pdp1_defs.svh", "amd_am2901_props.sv": S / "formal/amd_am2901_props.sv",
       "amd_am2910_props.sv": S / "formal/amd_am2910_props.sv"}

GROUPS = {   # opcode group, last clock (the end-of-instruction check)
    "logic": ("op <= 5'o16", 50), "add": ("op == 5'o20", 50), "sub": ("op == 5'o21", 50),
    "index": ("op >= 5'o22 && op <= 5'o25", 50), "mus": ("op == 5'o26", 50), "dis": ("op == 5'o27", 50),
    "other": ("op == 5'o17 || (op >= 5'o30 && op != 5'o33)", 50),
    "shift1": ("op == 5'o33 && (insn[10:9] != 2'd3)", 60),
    "shift2": ("op == 5'o33 && (insn[10:9] == 2'd3)", 90)}
ANY = "op != 5'o33"
JOBS = {f"prove_{k}": ("prove", g, n, None, None) for k, (g, n) in GROUPS.items()}
for name, group, last, what in [
        ("done", ANY, 50, "done"), ("overflow", "op == 5'o21", 50, "done && t_ov && t_ac == 18'o400001"),
        ("indirect", "op == 5'o20", 50, "done && i5 && t_ac == 18'o123456"),
        ("illegal", "op == 5'o36", 50, "illegal && cyc == 8'd50"), ("halt", "op == 5'o37", 50, "halted && !illegal"),
        ("shift9", "op == 5'o33", 90, "done && insn[10:9] == 2'd3 && n == 4'd9 && t_ac == 18'o707070")]:
    JOBS[f"cover_{name}"] = ("cover", group, last, what, None)
for name, group, last, fault in [
        # power-up contents of the slice word that dzm stores (found by this proof)
        ("dzm_reset", "op == 5'o16", 50, ("pdp1_uc.sv", r"(12'h001: word_o = 104'h)[0-9a-f]{3}", r"\g<1>002")),
        # failure note 2026-12-24: unused opcodes entered the DECtape microcode
        ("illegal", "op == 5'o36", 50, ("pdp1_microseq.sv", r"(default:\s+op_entry = )12'h100", r"\g<1>12'h0F0")),
        # overflow from one operand sign only
        ("overflow", "op == 5'o20", 50, ("pdp1_datapath.sv", r"~\(sgn_a_q \^ sgn_d_q\) & ", "")),
        # arithmetic left shift loses the sign
        ("sal", "op == 5'o33 && insn[10:9] == 2'd1", 60, ("pdp1_datapath.sv", r"if \(uc_i\.shf_sign\)", "if (1'b0)"))]:
    JOBS[f"mutant_{name}"] = ("mutant", group, last, None, fault)


def run(name):
    kind, group, last, cover, fault = JOBS[name]
    w = S / "work/formal" / name
    w.mkdir(parents=True, exist_ok=True)
    for f, path in {**SRC, **INC}.items():
        text = path.read_text()
        if fault and fault[0] == f:
            text, n = re.subn(fault[1], fault[2], text)
            if n != 1:
                return name, False, f"fault pattern matched {n} times", 0
        (w / f).write_text(text)
    top = w / "pdp1_isa_props.sv"
    top.write_text(f"`define GROUP ({group})\n`define LAST {last}\n" + (f"`define COVER {cover}\n" if cover else "")
                   + top.read_text())
    (w / "run.ys").write_text("\n".join([
        "read_verilog -formal -sv -DFORMAL -I . " + " ".join(SRC),
        "prep -flatten -top pdp1_isa_props", "memory_map", "techmap t:$shiftx t:$shift t:$shr t:$shl",
        "setundef -undriven -anyseq", "setundef -anyseq", "clk2fflogic", "opt_clean",
        "formalff -setundef -clk2ff -ff2anyinit -hierarchy", "setundef -undriven -anyseq", "opt -fast",
        "opt -full", "techmap", "opt -fast", "dffunmap", "aigmap", "opt_clean",
        "write_aiger -I -B -zinit -no-startoffset -map isa.aim isa.aig"]) + "\n")
    t = time.time()
    y = subprocess.run(["yosys", "-ql", "yosys.log", "run.ys"], cwd=w, capture_output=True, text=True)
    if y.returncode:
        return name, False, "yosys: " + (y.stderr.strip().splitlines() or ["failed"])[-1], time.time() - t
    # Two half-cycles a clock, three clocks of reset.
    frames = 2 * (last + 4)
    (w / "cex.txt").unlink(missing_ok=True)
    out = subprocess.run(["yosys-abc", "-c", f"read_aiger isa.aig; fold; strash; bmc3 -F {frames}; write_cex -a cex.txt"],
                         cwd=w, capture_output=True, text=True).stdout
    (w / "abc.log").write_text(out)
    clean = f"No output asserted in {frames} frames" in out
    hit = re.search(r"Output \d+ of miter .* was asserted in frame (\d+)", out)
    if not clean and not hit:
        return name, False, "abc gave no verdict: " + out.strip()[-160:], time.time() - t
    text = "no counterexample" if clean else f"counterexample at half-cycle {hit.group(1)}: {constants(w)}"
    return name, clean == (kind == "prove"), text, time.time() - t


def constants(w):
    """The arbitrary constants of the counterexample, from ABC's first input vector."""
    rows = [l for l in (w / "cex.txt").read_text().split() if set(l) <= set("01x")]
    v = collections.Counter()
    for l in (w / "isa.aim").read_text().splitlines():
        p = l.split()
        if len(p) >= 4 and p[0] == "init" and p[3] in ("insn", "ac0", "io0", "w1", "w2"):
            v[p[3]] += (rows[1][int(p[1])] == "1") << int(p[2])
    return " ".join(f"{k}={v[k]:06o}" for k in ("insn", "ac0", "io0", "w1", "w2"))


def main():
    # The cut Y -> shift/D -> Y path is sound only while every microinstruction that uses it selects dest=2.
    bad = [l.strip() for l in (S / "src/microcode/pdp1_uc.uc").read_text().splitlines()
           if re.search(r"\bd=(Y|SHF)\b", l.split(";")[0]) and not re.search(r"\bdest=2\b", l)]
    print(f"formal loop gate: {'FAIL ' + str(bad) if bad else 'PASS'}")
    names = sys.argv[1:] or list(JOBS)
    fails = len(bad)
    with cf.ThreadPoolExecutor(int(os.environ.get("FORMAL_JOBS", max(1, (os.cpu_count() or 2) - 1)))) as ex:
        for f in cf.as_completed([ex.submit(run, n) for n in names]):
            name, ok, text, sec = f.result()
            fails += not ok
            print(f"formal {name}: {'PASS' if ok else 'FAIL'} {text} ({sec:.0f} s)", flush=True)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
