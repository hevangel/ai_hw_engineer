# Sourced by the run scripts, from the design folder.
#   YOSYS    a Yosys with read_slang (default: yosys)
#   PYTHON   default: python3
#   JOBS     compilers and test processes at a time (default: number of processors)
PYTHON=${PYTHON:-python3}
YOSYS=${YOSYS:-yosys}
JOBS=${JOBS:-$(nproc)}
export PYTHONDONTWRITEBYTECODE=1

python_packages() {
    if ! "$PYTHON" -c "import capstone, unicorn" 2> /dev/null; then
        [ -d work/python/capstone ] || "$PYTHON" -m pip install --quiet --root-user-action=ignore \
            --target work/python unicorn==2.1.4 capstone==5.0.6
        export PYTHONPATH="$PWD/work/python${PYTHONPATH:+:$PYTHONPATH}"
    fi
}
