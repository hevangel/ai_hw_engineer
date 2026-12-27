#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_ata.py
python3 -m unittest discover -s tb -p test_protected_interrupt.py
python3 -m unittest discover -s tb -p test_oracle_window.py
python3 -m unittest discover -s tb -p test_trace_replay.py
python3 -m unittest discover -s tb -p test_diagnose_replay.py
python3 -m unittest discover -s tb -p test_confirm_replay.py
python3 -m unittest discover -s tb -p test_archive_window.py
python3 -m unittest discover -s tb -p test_audit_ata_replay.py
set -- "${P5_BIOS:?Set P5_BIOS to BIOS-bochs-legacy, see README.md}"
if [ -n "${P5_VGA_ROM:-}" ]; then set -- "$1" "$P5_VGA_ROM"; fi
python3 tb/oracle.py "$@"
set -- src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv
verilator --lint-only -Wall --top-module p5_scalar "$@"
verilator --binary --timing -Wall --top-module tb_scalar --Mdir work/scalar "$@" tb/tb_scalar.sv
if [ -n "${P5_VGA_ROM:-}" ]; then
    work/scalar/Vtb_scalar +vga
else
    work/scalar/Vtb_scalar
fi
if [ -n "${P5_DISK:-}" ]; then
    python3 tb/oracle.py "$P5_BIOS" "${P5_VGA_ROM:?disk requires VGA}" "$P5_DISK"
    work/scalar/Vtb_scalar +vga "+disk=$P5_DISK"
fi
