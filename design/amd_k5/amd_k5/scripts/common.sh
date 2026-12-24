# Sourced by the run scripts, from the design folder.
#   JOBS     simulators and builds at a time (default: number of processors)
#   YOSYS    a Yosys with read_slang (default: yosys)
#   PYTHON   default: python3
PYTHON=${PYTHON:-python3}
YOSYS=${YOSYS:-yosys}
JOBS=${JOBS:-$(nproc)}
export PYTHONDONTWRITEBYTECODE=1
packages="src/k5_pkg.sv src/k5_sys_pkg.sv src/k5_uaddr_pkg.sv"

# The programs use the Keystone assembler and the Unicorn emulator.
python_packages() {
    if ! "$PYTHON" -c "import keystone, unicorn" 2> /dev/null; then
        [ -d work/python/unicorn ] || "$PYTHON" -m pip install --quiet --root-user-action=ignore --target work/python \
            unicorn==2.1.4 keystone-engine==0.9.2
        export PYTHONPATH="$PWD/work/python${PYTHONPATH:+:$PYTHONPATH}"
    fi
    unicorn=$("$PYTHON" -c "import os, unicorn; print(os.path.dirname(unicorn.__file__))")
}

# build NAME BENCH [verilator options]: work/sim/NAME/Vtb_k5 from tb/BENCH.cpp
build() {
    local name=$1 bench=$2 link="-lm"
    shift 2
    [ "$bench" != lockstep ] || link="-L$unicorn/lib -l:libunicorn.a -lpthread -lm"
    mkdir -p "work/sim/$name"
    verilator --cc --exe --build -j 2 -O3 --x-assign fast --x-initial fast --noassert -Wno-fatal -Wno-lint -Wno-style \
        -y src --Mdir "work/sim/$name" --top-module tb_k5 $packages tb/tb_k5.sv "tb/$bench.cpp" \
        -CFLAGS "-std=c++20 -O2 -I$PWD/tb -I${unicorn:-.}/include" -LDFLAGS "$link" -MAKEFLAGS "OPT_FAST=${OPT:--O1}" "$@" \
        > "work/sim/$name.log" 2>&1 || { tail -n 30 "work/sim/$name.log" >&2; return 1; }
}
