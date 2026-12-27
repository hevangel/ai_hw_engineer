# Sourced by the build, lint and synthesis scripts. ROOT must be set.
# design/ibm_vga is built with ATI_VGA_EXT; its own plane RAM is replaced by
# the 128 KB ati_vga_plane_ram.
V=$ROOT/../../ibm_vga/src
VGA_SRCS="$V/vga_rom.sv $V/vga_io_decode.sv $V/vga_general_regs.sv
$V/vga_sequencer.sv $V/vga_crtc.sv $V/vga_graphics_ctrl.sv $V/vga_display_fetch.sv
$V/vga_attribute_ctrl.sv $V/vga_dac.sv $V/ibm_vga.sv"
ATI_SRCS="$ROOT/src/ati_vga_plane_ram.sv $ROOT/src/ati18800_regs.sv $ROOT/src/ati_vga_scan.sv
$ROOT/src/ati_vga_mouse.sv $ROOT/src/ati_vga_rom.sv $ROOT/src/ati_vga_wonder.sv"
