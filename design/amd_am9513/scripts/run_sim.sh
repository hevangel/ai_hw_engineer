#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=${WORK_DIR:-"$DESIGN_DIR/work/sim"}

case ${1:-} in
    "") set -- ;;
    --coverage) set -- --coverage ;;
    *) echo "Usage: $0 [--coverage]" >&2; exit 2 ;;
esac

for rev in 0 1; do
    build="$WORK_DIR/rev$rev"
    mkdir -p "$build"
    echo "Building and running Am9513 REV_A=$rev"
    if ! verilator --cc --exe --build -j 2 -Wall "$@" \
        --top-module amd_am9513 -GREV_A="1'b$rev" --Mdir "$build/obj" \
        -CFLAGS "-std=c++17 -O2 -DAM9513_REV_A=$rev" \
        "$DESIGN_DIR/src/amd_am9513.sv" "$DESIGN_DIR/tb/tb_top.cpp" > "$build/build.log" 2>&1; then
        cat "$build/build.log" >&2
        exit 1
    fi
    (cd "$build" && ./obj/Vamd_am9513)
done
