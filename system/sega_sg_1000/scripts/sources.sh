# RTL source list shared by every build (source with ROOT set).
RTL="$ROOT/design/zilog_z80/src/zilog_z80_alu.sv
$ROOT/design/zilog_z80/src/zilog_z80.sv
$ROOT/design/zilog_z80/src/zilog_z80_timed.sv
$ROOT/design/ti_tms9918a/src/ti_tms9918a.sv
$ROOT/design/ti_sn76489/src/ti_sn76489an.sv
$ROOT/system/sega_sg_1000/src/sg_memory.sv
$ROOT/system/sega_sg_1000/src/sega_sg_1000.sv"
INC="-I$ROOT/design/zilog_z80/src"
