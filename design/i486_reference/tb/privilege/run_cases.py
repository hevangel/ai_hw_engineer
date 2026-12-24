#!/usr/bin/env python3
"""Assemble every case, run it on each DUT, compare with the expectation. The exit
status is 1 for a mismatch that OPEN does not list and for an OPEN entry that matches.
Usage: run_cases.py WORKDIR base.s cases_module dut=binary[:profile] ...  [-v]"""
import importlib, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, H); sys.dont_write_bytecode = True

# Differences left as they are because Intel's texts disagree. See the README.
OPEN = {("i386", "task.jmp-clears-nt"), ("ref", "task.jmp-clears-nt"), ("i286", "task.ss-rpl-mismatch"),
        ("i286", "task.ss-read-only"), ("i286", "task.ds-dpl0-in-ring3-task")}
# Results in which a processor's own manual differs from the one a case cites
DIFFERS = {("k5", "p5.rdtsc-tsd-v86"): dict(vec=6, err=0xffff),             # AMD 18524C p. 3-32: invalid opcode in V86 mode
           ("k5", "p5.cr4-reserved"): dict(vec=None, err=0, mark=1),        # AMD 18524C p. 3-3: bit 7 enables global pages
           ("k5", "vme.popf-cannot-set-if"): dict(m514=0xb0002)}            # K5 specification A18: faults push RF = 1
work, base, modname, *duts = [a for a in sys.argv[1:] if a != "-v"]; verbose = "-v" in sys.argv
cases = importlib.import_module(modname).C
os.makedirs(work, exist_ok=True)
base_text = open(os.path.join(H, base)).read()

def build(c):
    p = os.path.join(work, re.sub(r"[^\w.-]", "_", c["name"]))
    body = c["body"]
    text = (".set PAGING, 1\n" if c.get("paging") else "") + (".set NOTR, 1\n" if c.get("notr") else "") + base_text + "\ntest0:\n" + c["entry"].replace("\n", "\n") + "\n" + body + "\n.code32\n"
    text += open(os.path.join(H, base.replace(".s", "_tail.s"))).read()
    for lab in ("task_b", "task_v"):
        if not re.search(lab + r"\s*[:=]", body): text += f"\n.set {lab}, test0\n"
    open(p + ".s", "w").write(text)
    subprocess.run(f"as --32 {p}.s -o {p}.o && ld -m elf_i386 -Ttext=0 -e 0 {p}.o -o {p}.elf && objcopy -O binary -j .text {p}.elf {p}.bin && od -An -v -tx1 {p}.bin > {p}.hex",
                   shell=True, check=True)
    syms = {l.split()[2]: int(l.split()[0], 16) for l in subprocess.check_output(["nm", p + ".elf"], text=True).splitlines() if len(l.split()) == 3}
    return p, syms

def run(c, built, dut):
    name, binary, *prof = re.split("[=:]", dut); p, syms = built
    if c["only"] == "486" and prof == ["386"] or c["only"] == "286" and prof != ["286"]: return None
    if prof == ["p5"] and c["name"] in ("task.bad-ldt", "task.jmp-clears-nt"): return None   # the Pentium manual differs: 14.9.10, table 13-2
    dumps = sorted({int(k[1:], 16) for k in c["exp"] if re.fullmatch("m[0-9a-f]+", k)})
    out = subprocess.run([binary, f"+img={p}.hex", *[f"+w{i}={a:x}" for i, a in enumerate(dumps)]], capture_output=True, text=True).stdout
    m = {int(a, 16): int(b, 16) for a, b in re.findall(r"^([0-9a-f]+) ([0-9a-f]{8})$", out, re.M)}
    end, ios = re.search(r"END +(\w+) ios=(\d+)", out).groups()
    got = dict(end=end, vec=m[0x504] if m[0x500] else None, err=m[0x508], mark=m[0x53c] & 1, ivt=m[0x534] & 1, io=int(ios), two=(m[0x554], m[0x558], m[0x55c]) if m[0x500] and m[0x55c] else None)
    bad = []
    for k, want in {**c["exp"], **DIFFERS.get((name, c["name"]), {})}.items():
        g = m[int(k[1:], 16)] if re.fullmatch("m[0-9a-f]+", k) else got[k]
        if isinstance(want, str) and want in syms: want = syms[want]
        if re.fullmatch("m5[45][0-9a-f]", k) and want in (0, 1) and "setz" in c["body"]: g &= 0xff
        if g != want: bad.append(f"{k}: want {want if want is None or isinstance(want, str) else hex(want)}, got {g if g is None or isinstance(g, str) else hex(g)}")
    if "end" not in c["exp"] and end != "HALT": bad.append(f"end: {end}")
    return "; ".join(bad), got
with ThreadPoolExecutor(4) as ex:
    built = list(ex.map(build, cases))
    res = {(i, d): ex.submit(run, c, built[i], d) for i, c in enumerate(cases) for d in duts}
tot = {d: [0, 0, 0] for d in duts}
failed = False
for i, c in enumerate(cases):
    for d in duts:
        r = res[i, d].result()
        if r is None: continue
        bad, got = r; is_open = (d.split("=")[0], c["name"]) in OPEN
        failed |= bool(bad) != is_open
        tot[d][2 if bad and is_open else bool(bad)] += 1
        if is_open and not bad: bad = "listed as open but matches"
        if bad or verbose:
            v = "none" if got["vec"] is None else f"{got['vec']:02x}({got['err']:x})"
            if m2 := got["two"]: v += f", then {m2[0]:02x}({m2[1]:x}) at {m2[2]:x}"
            print(f"{('OPEN' if is_open else 'MISMATCH') if bad else 'MATCH':8} {d.split('=')[0]:5} {c['name']:44} {bad or 'ok'}  [end={got['end']} first exception={v} body-finished={got['mark']}]  <{c['src']}>")
for d in duts: print(f"{d.split('=')[0]}: {tot[d][0]} match, {tot[d][1]} mismatch, {tot[d][2]} open")
sys.exit(failed)
