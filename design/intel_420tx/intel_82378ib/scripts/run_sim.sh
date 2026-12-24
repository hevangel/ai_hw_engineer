#!/bin/sh
# tb_main: the particular blocks against the data book tables.
# tb_pci: the whole bridge driven from its PCI pins.
set -e
. "$(dirname "$0")/sources.sh"
W=$HERE/work
mkdir -p "$W"
build() {   # name top testbench sources
    name=$1 top=$2 tb=$3
    shift 3
    verilator --cc --exe --build $VFLAGS --top-module "$top" --Mdir "$W/$name" \
        -o sim "$@" "$HERE/tb/$tb" > "$W/$name.log" 2>&1 ||
        { echo "build FAILED: $W/$name.log" >&2; exit 1; }
    "$W/$name/sim"
}
build core intel_82378ib_core tb_main.cpp "$HERE"/src/intel_82378ib_core.sv \
    "$HERE"/src/sio_cfg.sv "$HERE"/src/sio_memdec.sv "$HERE"/src/sio_iodec.sv \
    "$HERE"/src/sio_arbiter.sv "$HERE"/src/sio_bios_timer.sv
build pci intel_82378ib tb_pci.cpp $SRC
