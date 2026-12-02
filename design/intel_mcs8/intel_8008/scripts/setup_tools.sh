#!/bin/sh
# Reproducible EDA tool setup used for the issue #318 evidence runs, for hosts
# without apt/conda/docker (pip only). Installs into $TOOLS (default
# ../../../../tools next to the repo checkout, outside git) and writes
# $TOOLS/env.sh. Source it before the run_*.sh scripts:
#   sh scripts/setup_tools.sh && . "$TOOLS/env.sh"
# Components (PyPI): yowasp-yosys (yosys, sby, smtbmc), z3-solver, yices-solver (yices-smt2), pyosys wheel
# (native yosys-abc for the "abc pdr" engine), verilator wheel (prebuilt).
# Workarounds: the verilator wheel needs perl FindBin and C++20 coroutine flags
# for GCC 11 (-fcoroutines) patched into verilated.mk.
set -eu
TOOLS=${TOOLS:-$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)/../tools}
mkdir -p "$TOOLS/bin" "$TOOLS/dl" "$TOOLS/perl5"
TOOLS=$(CDPATH= cd -- "$TOOLS" && pwd)
python3 -m venv "$TOOLS/venv"
"$TOOLS/venv/bin/pip" install -q yowasp-yosys z3-solver yices-solver
"$TOOLS/venv/bin/pip" download -q --no-deps -d "$TOOLS/dl" pyosys verilator
"$TOOLS/venv/bin/pip" install -q "$TOOLS"/dl/verilator-*.whl
(cd "$TOOLS" && mkdir -p pyosys_x && cd pyosys_x && python3 -m zipfile -e ../dl/pyosys-*.whl . && chmod +x pyosys/yosys-abc)
for p in yosys sby yosys-smtbmc yosys-witness; do
  printf '#!/bin/sh\nexec %s/venv/bin/yowasp-%s "$@"\n' "$TOOLS" "$p" >"$TOOLS/bin/$p"
done
printf '#!/bin/sh\nexec %s/pyosys_x/pyosys/yosys-abc "$@"\n' "$TOOLS" >"$TOOLS/bin/yosys-abc"
ln -sf "$TOOLS/venv/bin/z3" "$TOOLS/bin/z3"
ln -sf "$TOOLS/venv/bin/yices-smt2" "$TOOLS/bin/yices-smt2"
FB=$(find / -name FindBin.pm -path '*perl5*' 2>/dev/null | head -1)
[ -n "$FB" ] && cp "$FB" "$TOOLS/perl5/"
V=$("$TOOLS/venv/bin/python" -c 'import verilator,os;print(os.path.dirname(verilator.__file__))')
printf '#!/bin/sh\nexport PERL5LIB=%s/perl5\nexec %s/bin/verilator "$@"\n' "$TOOLS" "$V" >"$TOOLS/bin/verilator"
sed -i 's/^CFG_CXXFLAGS_COROUTINES =.*/CFG_CXXFLAGS_COROUTINES = -fcoroutines/; s/^CFG_CXXFLAGS_STD_NEWEST =.*/CFG_CXXFLAGS_STD_NEWEST = -std=gnu++20/' "$V/include/verilated.mk"
chmod +x "$TOOLS"/bin/*
echo "export PATH=$TOOLS/bin:\$PATH" >"$TOOLS/env.sh"
echo "tools installed in $TOOLS; source $TOOLS/env.sh"
