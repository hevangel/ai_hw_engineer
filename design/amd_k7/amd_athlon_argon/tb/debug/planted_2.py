#!/usr/bin/env python3
"""Plants faults in the decode pipeline, one at a time in a copy, and checks that a test or proof finds each.

usage: planted_2.py [NUMBER ...]          run_sim.sh has to have worked before. Needs what that script needs.
"""
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
WORK = os.path.join(HERE, "work", os.path.basename(sys.argv[0])[:-3])
# File, old text, new text, the parts that may find it ("scan": the proof)
COUNT = "700"                                   # programs
ALL = "map stream rate integer x87 table rules"
FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", ALL),      # unchanged: everything has to pass
    ("k7_predecode", "if (b[i] == 8'h66) c.osz = 1'b1;", "", "stream"),
    ("k7_predecode", "f[i] = c.vec; kind", "f[i] = 1'b0; kind", "table"),
    ("k7_predecode", "if (c.disp0 && b[i][2:0] == 3'd5)", "if (b[i][2:0] == 3'd5)", "table"),
    ("k7_scan", "if (n[2]) end_at = third;", "", "scan"),
    ("k7_scan", "(x.taken || x.exc != X_NONE)", "(x.exc != X_NONE)", "rules"),
    ("k7_scan", "if (!done1b) w_n[0].first = next1b;", "if (!done1b) w_n[0].first = w[1].first;", "stream"),
    ("k7_align1", "full[k] && !over[k] && !(k != 0 && (one || out[k].vec || out[0].vec))", "full[k] && !over[k]", "rate"),
    ("k7_align1", "full[0] ? over[0] : ", "full[0] ? 1'b0 : ", "rules"),
    ("k7_align1", "if (part) q_n[0].lo = part_lo;", "", "stream"),
    ("k7_align2", " || in.vec != kind[0]", "", "stream"),
    ("k7_align2", "total != 5'(in.len) || ", "", "stream"),
    ("k7_align2", "(in.taken && branch_kind(out.two, out.op, out.m) == B_NONE)", "1'b0", "stream"),
    ("k7_align2", " && (op_pfx || total <= 5'(in.len))", " && 1'b0", "rules"),
    ("k7_align2", "out.seg = {2'b10, in.b[i][0]}", "out.seg = {2'b10, !in.b[i][0]}", "integer"),
    ("k7_edec", "mop.st = mop.ma && mop.op != I_CMP;", "mop.st = mop.ma;", "integer"),
    ("k7_edec", "op[3] ? I_DEC : I_INC; mop.fw = 6'b111110;", "op[3] ? I_DEC : I_INC; mop.fw = '1;", "integer"),
    ("k7_edec", "if (mop.bv) mop.fr = mop.fw;", "", "integer"),
    ("k7_edec", "if (x[2] && x[0] && op != 8'hda) begin", "if (x[2] && !x[0] && op != 8'hda) begin", "x87"),
    ("k7_edec", "rm == 3'd4 ? 5'd6 :", "rm == 3'd4 ? 5'd7 :", "integer"),
    ("k7_edec", "8'hf6: mop.pipe = P_ADD;", "", "table"),
    ("k7_edec", "else if (mode.ts) mop.exc = X_NM;", "", "rules"),
    ("k7_pkg", "8'h8d: return r ? UD : d32 ? DIR : VEC;", "8'h8d: return r ? UD : DIR;", "table"),
    ("k7_pkg", "return x == 3'd5 || (r && x != 3'd4 && x != 3'd6) ? UD : VEC;", "return x == 3'd5 ? UD : VEC;", "map"),
    ("k7_mectl", "in.b[i][7:1] == 7'h79", "in.b[i] == 8'hf3", "table"),
    ("k7_decode", "if (!u_active && ed[0].v && about.redo) dead <= 1'b1;", "", "stream"),
]


def attempt(i):
    file, old, new, part = FAULTS[i]
    where = os.path.join(WORK, str(i))
    shutil.rmtree(where, ignore_errors=True)
    for d in ("src", "tb", "scripts", "ucode"):
        shutil.copytree(os.path.join(HERE, d), os.path.join(where, d))
    path = os.path.join(where, "ucode/k7.uc" if file == "k7.uc" else "src/" + file + ".sv")
    text = open(path).read()
    if text.count(old) != 1:
        return i, "text found %d times" % text.count(old)
    open(path, "w").write(text.replace(old, new))
    if file == "k7.uc":
        subprocess.run([sys.executable, "ucode/uasm.py"], cwd=where, check=True, capture_output=True)
    env = dict(os.environ, JOBS="1" if i else "4", COUNT=COUNT, PART=part)
    if part.startswith("prove "):                               # these parts of run_formal.sh
        env.update(PART=part[6:], LIMIT="600")
        script = "scripts/run_formal.sh"
    elif part == "scan":
        script = ". scripts/common.sh; . scripts/prove.sh; mkdir -p work/formal; " \
            "prove scan k7_scan src/k7_scan.sv prove '-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1'"
    else:
        script = "scripts/run_sim.sh"
    r = subprocess.run(["bash", "-c", script], cwd=where, env=env, capture_output=True, text=True)
    out = (r.stdout + r.stderr).strip().splitlines()
    if i == 0 and r.returncode:
        return i, "\n".join(out[-5:])
    found = r.returncode != 0 and any("AssertionError" in l and "never run" not in l and "never seen" not in l or "proof did fail" in l or re.fullmatch(r"pins: .* [1-9]\d* wrong", l) for l in out)
    reason = next((l for l in out if l.startswith("AssertionError") or ": want " in l), out[-1] if out else "")
    return i, ("found: " if found else "NOT FOUND: ") + reason[:110]


def main():
    chosen = [int(a) for a in sys.argv[1:]] or range(len(FAULTS))
    bad = 0
    if 0 in chosen:
        result = attempt(0)[1]
        print("unchanged:", "passes" if result.startswith("NOT") else "FAILS, nothing below would mean anything: " + result, flush=True)
        if not result.startswith("NOT"):
            sys.exit(2)
        chosen = [i for i in chosen if i]
    with ThreadPoolExecutor(int(os.environ.get("JOBS", 4))) as pool:
        for i, result in pool.map(attempt, chosen):
            print("%2d %-12s %-8s %s" % (i, FAULTS[i][0], FAULTS[i][3], result), flush=True)
            bad += not result.startswith("found")
    print("%d of %d planted faults found" % (len(chosen) - bad, len(chosen)))
    sys.exit(bad != 0)


if __name__ == "__main__":
    main()
