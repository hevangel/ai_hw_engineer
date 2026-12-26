#!/bin/sh
# Specification tables of both chips, the generated decoding tables, the microprogram ROM and the microinstruction table.
set -eu
cd "$(dirname "$0")"
python3 check_opcode_table.py
python3 gen_decode_tables.py --check
python3 gen_microcode.py --check
python3 check_microcode.py
for c in check_formats check_object_faults check_ipcs check_fp; do python3 "../../intel_43202/scripts/$c.py"; done
