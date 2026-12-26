#!/usr/bin/env python3
"""Differential oracle harness comparing dec_78034 RTL against host SIMH /usr/bin/vax (KA655).

For every test program:
1. Loads the identical memory image and initial registers (PC, SP, PSL, GPRs)
   into both host SIMH (/usr/bin/vax V3.8-1, KA655 CVAX+CFPA) and Verilator Vtb_dec_78034.
2. Asserts exact expected HALT PC on BOTH SIMH and RTL (no land-tolerant tests).
3. Asserts bit-exact agreement on R0..R11, AP, FP, SP, PC, PSL, and dumped RAM.
4. Optionally asserts minimum on-chip cache hits (min_cache_hits).
"""

from __future__ import annotations

import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

CPU_DIR = Path(__file__).resolve().parents[1]
WORK_DIR = CPU_DIR / "work"
REPO_ROOT = Path(__file__).resolve().parents[4]
DOCKER_IMG = "hevangel/ai-hw-engineer:latest"

REG_NAMES = [f"R{i}" for i in range(12)] + ["AP", "FP", "SP", "PC", "PSL"]


@dataclass
class Program:
    name: str
    segments: list[tuple[int, bytes]]
    expected_halt_pc: int
    start_pc: int = 0x200
    start_sp: int = 0x10000
    start_psl: int = 0x041F0000
    dump_base: int = 0
    dump_words: int = 0
    max_cycles: int = 300000
    init_regs: dict[str, int] = field(default_factory=dict)
    rtl_only: bool = False
    check_psl_mask: int = 0xFFFFFFFF
    check_regs: list[str] = field(default_factory=lambda: list(REG_NAMES))
    wait_cycles: int = 0
    irq_cyc: int = -1
    irq_lvl: int = 0
    irq_vec: int = 0
    min_cache_hits: int = 0
    rtl_check_eq: dict[str, int] = field(default_factory=dict)
    rtl_check_min: dict[str, int] = field(default_factory=dict)
    note: str = ""


def _parse_simh_regs(text: str) -> dict[str, int]:
    out: dict[str, int] = {}
    for rn in REG_NAMES:
        m = re.search(rf"\b{rn}:\s*([0-9A-Fa-f]+)", text)
        if m:
            out[rn] = int(m.group(1), 16)
    return out


def _parse_simh_mem(text: str, dump_base: int, dump_words: int) -> dict[int, int]:
    mem: dict[int, int] = {}
    for w in range(dump_words):
        addr = dump_base + 4 * w
        m = re.search(rf"(?m)^(?:sim>\s*)?{addr:X}:\s*([0-9A-Fa-f]+)", text)
        if m:
            mem[addr] = int(m.group(1), 16)
    return mem


def run_simh(prog: Program) -> tuple[dict[str, int], dict[int, int], str]:
    lines = ["set cpu 16m", "set cpu idle=off"]
    for base, data in prog.segments:
        i = 0
        n = len(data)
        while i < n:
            addr = base + i
            if (addr & 3) == 0 and (i + 4) <= n:
                word = int.from_bytes(data[i:i + 4], "little")
                lines.append(f"dep {addr:x} {word:x}")
                i += 4
            else:
                lines.append(f"dep -b {addr:x} {data[i]:x}")
                i += 1
    lines.append(f"dep pc {prog.start_pc:x}")
    lines.append(f"dep sp {prog.start_sp:x}")
    lines.append(f"dep psl {prog.start_psl:x}")
    for rn, val in prog.init_regs.items():
        lines.append(f"dep {rn.lower()} {val & 0xFFFFFFFF:x}")
    lines.append(f"go {prog.start_pc:x}")
    for rn in REG_NAMES:
        lines.append(f"ex {rn.lower()}")
    if prog.dump_words > 0:
        end_addr = prog.dump_base + 4 * (prog.dump_words - 1)
        lines.append(f"ex {prog.dump_base:x}-{end_addr:x}")
    lines.append("quit")
    script = "\n".join(lines) + "\n"

    proc = subprocess.run(
        ["/usr/bin/vax"],
        input=script,
        text=True,
        capture_output=True,
        timeout=30,
    )
    out = proc.stdout + "\n" + proc.stderr
    regs = _parse_simh_regs(out)
    mem = _parse_simh_mem(out, prog.dump_base, prog.dump_words)
    return regs, mem, out


def _write_hex_img(path: Path, segments: list[tuple[int, bytes]]) -> None:
    with path.open("w") as f:
        for base, data in segments:
            for i, b in enumerate(data):
                f.write(f"{base + i:08x} {b:02x}\n")


def run_rtl(prog: Program, trace: bool = False) -> tuple[str, dict[str, int], dict[int, int], int, int, int, int, str]:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    img_path = WORK_DIR / f"{prog.name}.img"
    _write_hex_img(img_path, prog.segments)
    rel_img = f"design/dec_cvax/dec_78034/work/{prog.name}.img"
    args = [
        f"+img={rel_img}",
        f"+pc={prog.start_pc:x}",
        f"+sp={prog.start_sp:x}",
        f"+psl={prog.start_psl:x}",
        f"+wait={prog.wait_cycles}",
        f"+max_cycles={prog.max_cycles}",
        f"+dump_base={prog.dump_base:x}",
        f"+dump_words={prog.dump_words}",
    ]
    if prog.irq_cyc >= 0:
        args.extend([
            f"+irq_cyc={prog.irq_cyc}",
            f"+irq_lvl={prog.irq_lvl:x}",
            f"+irq_vec={prog.irq_vec:x}",
        ])
    if trace:
        args.append("+trace=1")
    cmd = [
        "docker", "run", "--rm",
        "-v", f"{REPO_ROOT}:/workspace",
        "-w", "/workspace",
        DOCKER_IMG,
        "./design/dec_cvax/dec_78034/work/obj_dir/Vtb_dec_78034",
        *args,
    ]
    proc = subprocess.run(cmd, text=True, capture_output=True, timeout=60)
    out = proc.stdout + "\n" + proc.stderr
    status = "ERROR"
    regs: dict[str, int] = {}
    mem: dict[int, int] = {}
    cycles = 0
    retired = 0
    cache_hits = 0
    cache_misses = 0
    for line in out.splitlines():
        parts = line.strip().split()
        if not parts:
            continue
        if parts[0] == "STATUS":
            status = parts[1]
        elif parts[0] == "CYCLES":
            cycles = int(parts[1])
        elif parts[0] == "RETIRED":
            retired = int(parts[1])
        elif parts[0] == "CACHE_HITS":
            cache_hits = int(parts[1])
        elif parts[0] == "CACHE_MISSES":
            cache_misses = int(parts[1])
        elif parts[0] in REG_NAMES and len(parts) == 2:
            regs[parts[0]] = int(parts[1], 16)
        elif parts[0] == "MEM" and len(parts) == 3:
            mem[int(parts[1], 16)] = int(parts[2], 16)
    return status, regs, mem, cycles, retired, cache_hits, cache_misses, out


def check_program(prog: Program, trace_on_fail: bool = False) -> tuple[bool, str]:
    status, r_regs, r_mem, cycles, retired, hits, misses, r_out = run_rtl(prog, trace=False)
    if status != "HALTED":
        if trace_on_fail:
            _, _, _, _, _, _, _, t_out = run_rtl(prog, trace=True)
            return False, f"{prog.name}: RTL {status} (retired={retired}, pc={r_regs.get('PC', -1):#x})\n" + "\n".join(t_out.splitlines()[-30:])
        return False, f"{prog.name}: RTL {status} (cycles={cycles}, retired={retired}, hits={hits}, misses={misses})"

    if hits < prog.min_cache_hits:
        return False, f"{prog.name}: FAIL -> cache_hits={hits} < min_cache_hits={prog.min_cache_hits} (misses={misses})"

    if prog.rtl_only:
        errs_rtl: list[str] = []
        if r_regs.get("PC") != prog.expected_halt_pc:
            errs_rtl.append(f"RTL HALT PC {r_regs.get('PC', -1):#x} != expected {prog.expected_halt_pc:#x}")
        for rn, exp in prog.rtl_check_eq.items():
            if r_regs.get(rn) != exp:
                errs_rtl.append(f"{rn}: rtl={r_regs.get(rn, -1):#x} != expected {exp:#x}")
        for rn, mn in prog.rtl_check_min.items():
            if r_regs.get(rn, -1) < mn:
                errs_rtl.append(f"{rn}: rtl={r_regs.get(rn, -1):#x} < min {mn:#x}")
        if errs_rtl:
            return False, f"{prog.name}: FAIL -> " + "; ".join(errs_rtl)
        return True, f"PASS {prog.name} (RTL-only, cyc={cycles}, ret={retired}, halt_pc={r_regs['PC']:#x})"

    s_regs, s_mem, _ = run_simh(prog)
    errs: list[str] = []
    if s_regs.get("PC") != prog.expected_halt_pc:
        errs.append(f"SIMH HALT PC {s_regs.get('PC', -1):#x} != expected {prog.expected_halt_pc:#x}")
    if r_regs.get("PC") != prog.expected_halt_pc:
        errs.append(f"RTL HALT PC {r_regs.get('PC', -1):#x} != expected {prog.expected_halt_pc:#x}")
    for rn in prog.check_regs:
        sv = s_regs.get(rn)
        rv = r_regs.get(rn)
        if sv is None or rv is None:
            errs.append(f"{rn}: missing simh={sv} rtl={rv}")
            continue
        if rn == "PSL":
            if (sv & prog.check_psl_mask) != (rv & prog.check_psl_mask):
                errs.append(f"PSL: simh={sv:08x} rtl={rv:08x} (mask={prog.check_psl_mask:08x})")
        elif sv != rv:
            errs.append(f"{rn}: simh={sv:08x} rtl={rv:08x}")
    for w in range(prog.dump_words):
        addr = prog.dump_base + 4 * w
        sm = s_mem.get(addr)
        rm = r_mem.get(addr)
        if sm != rm:
            errs.append(f"MEM[{addr:08x}]: simh={sm if sm is None else f'{sm:08x}'} rtl={rm if rm is None else f'{rm:08x}'}")

    if errs:
        detail = f"{prog.name}: FAIL -> " + "; ".join(errs)
        if trace_on_fail:
            _, _, _, _, _, _, _, t_out = run_rtl(prog, trace=True)
            detail += "\n  --- RTL tail trace ---\n  " + "\n  ".join(t_out.splitlines()[-25:])
        return False, detail
    cache_tag = f", hits={hits}, misses={misses}" if (hits or misses) else ""
    return True, f"PASS {prog.name} (cyc={cycles}, ret={retired}, halt_pc={r_regs['PC']:#x}{cache_tag})"
