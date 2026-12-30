# Source lists, sourced by the other scripts from the system folder.
cdc=../../design/intel_420tx/intel_82424tx
sio=../../design/intel_420tx/intel_82378ib
cpu=../../design/i486_reference
x386=../../design/intel_80386/intel_80386dx/src
x87=../../design/intel_8087/src
CPU_SRC="$x386/intel_80386_pkg.sv $x386/intel_80386_decode.sv
    $x386/intel_80386_divider.sv $x386/intel_80386_core.sv
    $x87/intel_8087_alu.sv $x87/intel_8087_trans.sv $x87/intel_8087.sv
    ../../design/intel_80387/intel_80387dx/src/intel_80387_cpi.sv
    $cpu/src/i486_reference_cache.sv
    $cpu/src/i486_reference_cache_controller.sv $cpu/src/i486_reference.sv
    $cpu/src/i486_reference_bus32.sv $cpu/src/i486_reference_native32.sv"
CDC_SRC=$(cd $cdc && . scripts/sources.sh && for f in $SRC; do printf '%s ' "$cdc/$f"; done)
CDC_SRC="$CDC_SRC ../../design/intel_420tx/intel_82423tx/src/dpu_fifo.sv
    ../../design/intel_420tx/intel_82423tx/src/intel_82423tx.sv
    ../../design/intel_420tx/src/intel_420tx_host.sv"
SIO_SRC="$(ls $sio/src/*.sv) ../../design/intel_8259/src/intel_8259.sv
    ../../design/intel_8237/src/intel_8237.sv
    ../../design/intel_8253_8254/src/intel_8253_8254.sv"
