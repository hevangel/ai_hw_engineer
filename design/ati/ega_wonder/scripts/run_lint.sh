#!/bin/sh
# Verilator -Wall lint of the synthesizable RTL; any warning fails.
# The card top includes the IBM EGA model from design/ibm_ega (unmodified).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S=$ROOT/src
E=$ROOT/../../ibm_ega/src
echo "== lint (verilator -Wall) ati_egaw_gate"
verilator --lint-only -Wall --top-module ati_egaw_gate "$S/ati_egaw_gate.sv"
echo "== lint (verilator -Wall) ati_ega_wonder (card top with the IBM EGA model)"
verilator --lint-only -Wall --top-module ati_ega_wonder \
    "$E/ega_plane_ram.sv" "$E/ega_rom.sv" "$E/ega_io_decode.sv" "$E/ega_ext_regs.sv" \
    "$E/ega_sequencer.sv" "$E/ega_crtc.sv" "$E/ega_graphics_ctrl.sv" \
    "$E/ega_display_fetch.sv" "$E/ega_attribute_ctrl.sv" "$E/ibm_ega.sv" \
    "$S/ati_egaw_gate.sv" "$S/ati_egaw_rom.sv" "$S/ati_ega_wonder.sv"
echo "PASS: lint clean"
