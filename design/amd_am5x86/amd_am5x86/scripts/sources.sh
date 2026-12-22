# Source lists, relative to the design folder. Sourced by the run scripts.
core=../../intel_80386/intel_80386dx/src
x87=../../intel_8087/src
cpi=../../intel_80387/intel_80387dx/src
includes=("-I$core" "-I$x87")
shared=("$core"/intel_80386_{pkg,decode,divider,core}.sv
        "$x87"/intel_8087{_alu,_trans,}.sv "$cpi/intel_80387_cpi.sv")
cache=(src/amd_am5x86_{pkg,cache,cache_controller,bus}.sv)
chip=("${cache[@]}" src/amd_am5x86_{clock,unit}.sv src/amd_am5x86.sv)
