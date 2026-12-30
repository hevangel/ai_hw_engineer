#!/usr/bin/env bash
# Clocks of the C programs of tb/bench on this core, the K5 and the Pentium of
# this repository, with their data in the first-level caches. Needs the benches:
#   this core  scripts/build_core.sh core
#   K5         work/sim/lockstep/Vtb_k5 of its scripts/run_sim.sh
#   Pentium    work/arch_obj/Vtb_arch of its scripts/run_core.sh
set -euo pipefail
cd "$(dirname "$0")/.."
k5=../../amd_k5/amd_k5/work/sim/lockstep/Vtb_k5
p5=../../intel_pentium/p5/work/arch_obj/Vtb_arch
d=work/bench
names=$(python tb/bench/images.py $d); names=${names% WALK}
for n in $names; do
    echo "work/core/lockstep -stall 30000 $d/$n.bin > $d/$n.p6log"
    echo "$k5 $d/$n.bin > $d/$n.k5log"
    echo "$p5 +dir=$d/$n.p5 > $d/$n.p5log 2>&1 || ! grep '^checksum\|timeout' $d/$n.p5log"   # it reports the clocks as a difference
done | tr '\n' '\0' | xargs -0 -P "${JOBS:-4}" -I{} sh -c 'timeout 300 sh -c "$1"' _ {}
python - $names <<'P'
import math, re, sys
g = {"k5": [], "p5": []}
print(f"{'':8}{'P6':>9}{'K5':>9}{'Pentium':>9}{'K5/P6':>8}{'P5/P6':>8}")
for n in sys.argv[1:]:
    t = lambda x: open(f"work/bench/{n}.{x}log").read()
    p6, k5 = (int(re.search(r"(\d+) clocks", t(x)).group(1)) for x in ("p6", "k5"))
    p5 = int(re.search(r"clocks: got ([0-9a-f]+)", t("p5")).group(1), 16)
    g["k5"].append(k5 / p6); g["p5"].append(p5 / p6)
    print(f"{n:8}{p6:9}{k5:9}{p5:9}{k5 / p6:8.2f}{p5 / p6:8.2f}")
m = lambda v: math.exp(sum(map(math.log, v)) / len(v))
print(f"{'geometric mean':35}{m(g['k5']):8.2f}{m(g['p5']):8.2f}")
P
