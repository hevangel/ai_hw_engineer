# Sourced by the build, lint and synthesis scripts. ROOT must be set.
# The scan unit, plane RAM and ROM are shared with design/ati/vga_wonder.
V=$ROOT/../../ibm_vga/src
W=$ROOT/../vga_wonder/src
VGA_SRCS="$V/vga_rom.sv $V/vga_io_decode.sv $V/vga_general_regs.sv
$V/vga_sequencer.sv $V/vga_crtc.sv $V/vga_graphics_ctrl.sv $V/vga_display_fetch.sv
$V/vga_attribute_ctrl.sv $V/vga_dac.sv $V/ibm_vga.sv"
ATI_SRCS="$W/ati_vga_plane_ram.sv $W/ati_vga_scan.sv $W/ati_vga_rom.sv
$ROOT/src/ati28800_regs.sv $ROOT/src/ati_inport_mouse.sv $ROOT/src/ati_vga_wonder_plus.sv"
