# RTL source list, sourced by the run scripts.
HERE=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$HERE/../.." && pwd)
SRC="$HERE/src/*.sv $D/intel_8259/src/intel_8259.sv $D/intel_8237/src/intel_8237.sv
     $D/intel_8253_8254/src/intel_8253_8254.sv"
# Waivers for the reused cores (unused outputs, timescale).
VFLAGS="-Wall -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY -Wno-TIMESCALEMOD"
