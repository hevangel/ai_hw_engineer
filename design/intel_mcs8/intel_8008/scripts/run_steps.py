#!/usr/bin/env python3
"""Resumable step driver for the Intel 8008 flow (issue #318).

State: build/state/<step>.done (JSON: command, tool versions, timestamp, log,
source hash), .fail, .running (pid/pgid). A done marker whose source hash
differs from the current tree is stale and the step is rerun. Evidence is
written to report/evidence/<step>.md and committed (only that file and the
step's declared paths) after each successful step.
"""
import hashlib, json, os, signal, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "--show-toplevel"], text=True).strip()
ST, LOG = os.path.join(ROOT, "build/state"), os.path.join(ROOT, "build/logs")
EVD = os.path.join(ROOT, "report/evidence")
TIMEOUT = 6600
REL = os.path.relpath(ROOT, REPO)
S = "sh " + REL + "/scripts/"
SB, MI = "system/scelbi_8b", "system/micral_n"

# name, command (run from repo root), description
STEPS = [
    ("lint", S + "run_lint.sh", "strict verilator lint, core and native top"),
    ("sim", S + "run_sim.sh", "directed, SCELBAL 200k, ring differential + legacy witness, opcode ledger, native pin tests, native mutants"),
    ("int_audit", S + "run_int_audit.sh", "interrupt and reset audit (T1I jam, RST vectors, HLT wake, wait, held request)"),
    ("formal_core_g1g2", "cd %s/formal && sby -j 2 -f intel_8008.sby prove_g1 prove_g2" % REL,
     "core PDR groups G1 (bus strobes, write bounds, READY freeze) and G2 (ring invariant, PC wrap)"),
    ("formal_core_g3", "cd %s/formal && sby -j 16 -f intel_8008.sby g3c0h0 g3c0h1 g3c0h2 g3c0h3 g3c1h0 g3c1h1 g3c1h2 g3c1h3 g3c2h0 g3c2h1 g3c2h2 g3c2h3 g3c3h0 g3c3h1 g3c3h2 g3c3h3" % REL,
     "core PDR group G3 (retirement contract), 16 partitions by class and op[7:6]"),
    ("formal_core_alu_logic", "cd %s/formal && sby -j 8 -f intel_8008.sby alu8 a4s0 a4s1 a4s2 a4s3 a4s4 a4s5 a4s6 a5s0 a6s0 a6s1 a6s2 a6s3 a6s4 a6s5 a6s6" % REL,
     "core PDR ALU result/flags for AND, OR (per source), XOR A and INR/DCR"),
    ("formal_core_cover", "cd %s/formal && sby -f intel_8008.sby cover" % REL, "SymbiYosys core cover"),
    ("formal_core_bmc", "cd %s/formal && sby -f intel_8008.sby bmc" % REL, "SymbiYosys core bmc"),
    ("formal_native_prove", "cd %s/formal && sby -f intel_8008_native.sby prove" % REL, "SymbiYosys native prove (free core stub)"),
    ("formal_native_cover", "cd %s/formal && sby -f intel_8008_native.sby cover" % REL, "SymbiYosys native cover"),
    ("formal_native_bmc", "cd %s/formal && sby -f intel_8008_native.sby bmc" % REL, "SymbiYosys native bmc"),
    ("formal_mutants", S + "run_formal_mutants.sh", "formal negative controls; every mutant must FAIL"),
    ("synth", S + "run_synth.sh", "yosys synth + check -assert, core and native"),
    ("scelbi_8b", "SCELBI_TEST_PORT=${SCELBI_TEST_PORT:-18080} sh %s/scripts/run_all.sh" % SB, "SCELBI 8B system regression (native 8008 via intel_8008_bus)"),
    ("micral_n", "MICRAL_TEST_PORT=${MICRAL_TEST_PORT:-18081} sh %s/scripts/run_all.sh" % MI, "Micral N system regression (native 8008 via intel_8008_bus)"),
]
# The 41 unbounded ALU partitions are split into one step per opcode group so a
# kill or timeout loses at most one group (about 7 partitions); finished groups
# keep their done markers and a relaunch continues with the rest.
ALU_GROUPS = [("a0", "ADD", range(7)), ("a1", "ADC", range(7)), ("a2", "SUB", range(7)),
              ("a3", "SBB", range(7)), ("a5", "XOR r", range(1, 7)), ("a7", "CP", range(7))]
for _g, _op, _rs in ALU_GROUPS:
    STEPS.insert([x[0] for x in STEPS].index("formal_mutants"),
                 ("formal_alu_" + _g, "cd %s/formal && sby -j 7 -f intel_8008.sby %s" % (REL, " ".join("%ss%d" % (_g, r) for r in _rs)),
                  "LONG: core PDR ALU result/flags for %s r (%d partitions)" % (_op, len(_rs))))
NAMES = [s[0] for s in STEPS]
# Long steps need more than one 30-minute sandbox session; they run with
# `run --long` or `only STEP` and are reported separately by `status`.
LONG = {"formal_alu_" + g[0] for g in ALU_GROUPS}


def sh(cmd, **kw):
    return subprocess.run(cmd, shell=True, text=True, capture_output=True, **kw)


DESIGN_INPUTS = [REL + "/src", REL + "/tb", REL + "/formal", REL + "/scripts", REL + "/references/simh_i8008.c",
                 REL + "/references/scelbal_sc1.bin"]
SYSTEM_INPUTS = {"scelbi_8b": [SB + "/src", SB + "/scripts", SB + "/host", SB + "/tb", SB + "/spec/reference", SB + "/oracle"],
                 "micral_n": [MI + "/src", MI + "/scripts", MI + "/host", MI + "/tb"]}


def src_hash(step=None):
    """Hash of the inputs a step depends on (design RTL/tb/formal/scripts; a
    system step adds its own system tree). The driver itself is excluded."""
    paths = [REL + "/src", REL + "/board"] + SYSTEM_INPUTS[step] if step in SYSTEM_INPUTS else DESIGN_INPUTS
    files = subprocess.check_output(["git", "-C", REPO, "ls-files", "-co", "--exclude-standard"] + paths,
                                    text=True).split()
    h = hashlib.sha256()
    for f in sorted(files):
        p = os.path.join(REPO, f)
        if os.path.isfile(p) and "run_steps" not in f and "__pycache__" not in f:
            h.update(f.encode()); h.update(open(p, "rb").read())
    return h.hexdigest()[:16]


def versions():
    out = {}
    for n, c in [("verilator", "verilator --version"), ("yosys", "yosys -V"), ("sby", "echo sby has no --version; $(command -v sby) sha256 $(sha256sum $(command -v sby) | cut -c1-12)"),
                 ("z3", "z3 --version"), ("yices", "yices-smt2 --version"), ("python", "python3 --version")]:
        r = sh(c)
        out[n] = (r.stdout or r.stderr).strip().split("\n")[0]
    return out


def marker(step, kind):
    return os.path.join(ST, step + "." + kind)


def state(step):
    m = marker(step, "done")
    if os.path.exists(m):
        d = json.load(open(m))
        return "done" if d.get("src_hash") == src_hash(step) else "stale"
    if os.path.exists(marker(step, "fail")):
        return "failed"
    return "pending"


def proc_start(pid):
    """Process start time (clock ticks since boot) from /proc, or None."""
    try:
        return open("/proc/%d/stat" % pid).read().rsplit(")", 1)[1].split()[19]
    except (OSError, IndexError):
        return None


def reap_orphan(step):
    m = marker(step, "running")
    if os.path.exists(m):
        try:
            j = json.load(open(m))
            # kill only if the recorded leader pid is still the same process
            # (same start time); a reused pid or pgid is left alone
            if proc_start(j["pid"]) == j.get("pstart") and j.get("pstart") is not None:
                os.killpg(j["pgid"], signal.SIGKILL)  # orphan of a killed driver
        except (ProcessLookupError, PermissionError, ValueError, KeyError):
            pass
        os.remove(m)


def run_step(step, cmd, desc):
    os.makedirs(ST, exist_ok=True); os.makedirs(LOG, exist_ok=True); os.makedirs(EVD, exist_ok=True)
    reap_orphan(step)
    for k in ("fail", "done"):
        if os.path.exists(marker(step, k)):
            os.remove(marker(step, k))
    log = os.path.join(LOG, step + ".log")
    t0 = time.time()
    full = "set -e; " + cmd
    print("[%s] start: %s" % (step, cmd), flush=True)
    with open(log, "w") as lf:
        p = subprocess.Popen(full, shell=True, cwd=REPO, stdout=lf, stderr=subprocess.STDOUT, start_new_session=True)
        json.dump({"pid": p.pid, "pgid": os.getpgid(p.pid), "pstart": proc_start(p.pid), "start": t0}, open(marker(step, "running"), "w"))
        def term(sig, frm):
            try: os.killpg(os.getpgid(p.pid), signal.SIGKILL)
            except ProcessLookupError: pass
            sys.exit(143)
        signal.signal(signal.SIGTERM, term); signal.signal(signal.SIGINT, term)
        try:
            rc = p.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            try: os.killpg(os.getpgid(p.pid), signal.SIGKILL)  # whole sby/yosys tree
            except ProcessLookupError: pass
            p.wait()
            rc = 124
    os.remove(marker(step, "running"))
    dt = int(time.time() - t0)
    tail = open(log, errors="replace").read().splitlines()[-12:]
    if rc != 0:
        why = "timeout" if rc == 124 else "exit %d" % rc
        json.dump({"cmd": cmd, "rc": rc, "why": why, "log": os.path.relpath(log, REPO), "secs": dt,
                   "when": time.strftime("%F %T")}, open(marker(step, "fail"), "w"))
        print("[%s] FAILED (%s) after %ds, log %s" % (step, why, dt, log), flush=True)
        return False
    ver = versions()
    rec = {"step": step, "cmd": cmd, "rc": 0, "secs": dt, "when": time.strftime("%F %T"),
           "log": os.path.relpath(log, REPO), "versions": ver, "src_hash": src_hash(step), "desc": desc}
    json.dump(rec, open(marker(step, "done"), "w"), indent=1)
    ev = os.path.join(EVD, step + ".md")
    with open(ev, "w") as f:
        f.write("# Step `%s`\n\n%s\n\n- Command (from repo root): `%s`\n- Result: PASS, %d s\n- Timestamp: %s\n- Source hash: %s\n- Log (not committed): `%s`\n- Tools: %s\n\nLast log lines:\n\n```\n%s\n```\n"
                % (step, desc, cmd, dt, rec["when"], rec["src_hash"], rec["log"],
                   "; ".join("%s=%s" % kv for kv in ver.items()), "\n".join(tail).encode("ascii", "replace").decode()))
    r = sh("git -C %s add %s && git -C %s commit -q -m %s -- %s" % (
        REPO, os.path.relpath(ev, REPO), REPO, json.dumps("design/intel_8008: step %s passed (%s)" % (step, desc[:60])),
        os.path.relpath(ev, REPO)))
    print("[%s] PASS in %ds%s" % (step, dt, "" if r.returncode == 0 else " (nothing to commit)"), flush=True)
    return True


def main():
    a = sys.argv[1:] or ["run"]
    cmd = a[0]
    if cmd == "list":
        for n, c, d in STEPS: print("%-22s %s" % (n, d))
    elif cmd == "status":
        bad = 0
        for n, c, d in STEPS:
            s = state(n); bad += s != "done" and (n not in LONG or "--long" in a)
            extra = ""
            if s == "done":
                j = json.load(open(marker(n, "done"))); extra = "%ss %s" % (j["secs"], j["when"])
            if s == "failed":
                j = json.load(open(marker(n, "fail"))); extra = "%s, log %s" % (j["why"], j["log"])
            print("%-22s %-8s %s%s" % (n, s, extra, "  [long]" if n in LONG else ""))
        sys.exit(1 if bad else 0)
    elif cmd == "reset":
        for n in [x for x in a[1:] if x != "--long"] or NAMES:
            assert n in NAMES, n
            reap_orphan(n)
            for k in ("done", "fail"):
                if os.path.exists(marker(n, k)): os.remove(marker(n, k))
            print("reset", n)
    elif cmd in ("run", "only"):
        want = a[1:] if cmd == "only" else [n for n in NAMES if n not in LONG or "--long" in a]
        for n in want: assert n in NAMES, n
        rc = 0
        for n, c, d in STEPS:
            if n not in want: continue
            s = state(n)
            if s == "done":
                print("[%s] done, skipped" % n); continue
            if not run_step(n, c, d):
                rc = 1  # continue with independent steps; failure is not marked done
        sys.exit(rc)
    else:
        sys.exit("usage: run_steps.sh [run [--long]|status [--long]|reset [STEP]|only STEP...|list]")


main()
