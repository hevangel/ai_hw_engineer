#!/bin/sh
# Compare the RTL with 86Box's Intel SIO. Needs the external/86box/86Box
# submodule (or BOX86=<dir>) and the simulator built by run_sim.sh.
set -e
cd "$(dirname "$0")/.."
sh oracle/build.sh work/oracle
[ -x work/pci/sim ] || sh scripts/run_sim.sh
python3 oracle/diff.py work/oracle/oracle_86box work/pci/sim
