#!/usr/bin/env bash
# Clocks of the C programs of tb/bench on this core, the K5 and the Pentium of
# this repository, with their data in the first-level caches. Needs the benches:
#   this core  scripts/build_core.sh core (or set P6_LOCKSTEP to the executable)
#   K5         work/sim/lockstep/Vtb_k5 of its scripts/run_sim.sh
#   Pentium    work/arch_obj/Vtb_arch of its scripts/run_core.sh
set -euo pipefail
cd "$(dirname "$0")/.."
k5=../../amd_k5/amd_k5/work/sim/lockstep/Vtb_k5
p5=../../intel_pentium/p5/work/arch_obj/Vtb_arch
export P6_LOCKSTEP=${P6_LOCKSTEP:-work/core/lockstep}
d=work/bench
names=$(python tb/bench/images.py $d); names=${names% WALK}
for n in $names; do
    echo "\"\$P6_LOCKSTEP\" -v -stall 30000 $d/$n.bin > $d/$n.p6log"
    echo "$k5 -v $d/$n.bin > $d/$n.k5log"
    # The Pentium bench reports elapsed clocks as a single expected
    # mismatch against zero. Require the other check (checksum) to pass.
    echo "$p5 +dir=$d/$n.p5 > $d/$n.p5log 2>&1 || grep -q '1 of 2 checks failed' $d/$n.p5log"
done | tr '\n' '\0' | xargs -0 -P "${JOBS:-4}" -I{} sh -c 'timeout 300 sh -c "$1"' _ {}
python - $names <<'P'
import re
import sys
from pathlib import Path
from statistics import geometric_mean

# The lockstep benches include terminal WBINVD and HLT. The P5
# program samples its TSC around run(), before those operations.
# Also compare the same retired code on P6 and K5 without cleanup.
def body(log):
    trace = []
    for line in log.splitlines():
        m = re.match(r"^\s*(\d+)\s+(?:\d+\s+)?([0-9a-f]{8}): (.*)", line)
        if not m:
            continue
        clk, ip, code = m.groups()
        if code.startswith("0f 09 f4"):
            break
        # Skip the boot stub at 80000h. The first instruction of entry
        # sets the seed, followed by the compiled workload.
        if trace or int(ip, 16) < 0x80000:
            trace.append((int(clk), ip))
    if len(trace) < 2:
        sys.exit("Missing benchmark retirement trace")
    return trace[-1][0] - trace[0][0], [ip for _, ip in trace]


def report(title, rows):
    print(title)
    print(f"{'':8}{'P6':>9}{'K5':>9}{'Pentium':>9}{'K5/P6':>8}{'P5/P6':>8}")
    for name, core, amd, pentium in rows:
        print(f"{name:8}{core:9}{amd:9}{pentium:9}{amd/core:8.2f}{pentium/core:8.2f}")
    k5_ratio = geometric_mean(a/c for _, c, a, _ in rows)
    p5_ratio = geometric_mean(p/c for _, c, _, p in rows)
    print(f"{'geometric mean':35}{k5_ratio:8.2f}{p5_ratio:8.2f}")


whole, timed = [], []
for n in sys.argv[1:]:
    p6, k5, p5 = (Path(f"work/bench/{n}.{x}log").read_text() for x in ("p6", "k5", "p5"))
    total = [int(re.search(r"^PASS .*?([0-9]+) clocks", log, re.M).group(1)) for log in (p6, k5)]
    pentium = int(re.search(r"clocks: got ([0-9a-f]+)", p5).group(1), 16)
    core, core_ips = body(p6)
    amd, amd_ips = body(k5)
    if core_ips != amd_ips:
        sys.exit(f"{n}: P6 and K5 retirement traces differ")
    whole.append((n, *total, pentium))
    timed.append((n, core, amd, pentium))

report("Lockstep totals including WBINVD and HLT (P5 uses RDTSC around run)", whole)
report("Entry retirement through the last instruction before WBINVD (P5 uses RDTSC around run)", timed)
P
