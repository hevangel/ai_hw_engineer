#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
yosys -p 'read_verilog -sv src/p5_code_read.sv
  synth -noabc -top p5_code_read
  check -assert
  stat'
# Keep the two data and tag arrays as memories.
yosys -p 'read_verilog -sv src/p5_code_read.sv src/p5_fetch.sv
  synth -top p5_fetch -run :fine
  check -assert
  stat'
yosys -p 'read_verilog -sv src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv
  synth -top p5_scalar -run :fine
  check -assert
  stat'
# Processor: generic synthesis to the fine stage, one module at a time, the
# others as black boxes. The packages need the slang frontend.
if yosys -p 'help read_slang' 2>&1 | grep -q 'read_slang \['; then SLANG=
elif yosys -m slang -p 'help read_slang' >/dev/null 2>&1; then SLANG='-m slang'
else echo "run_synth.sh: this Yosys has no read_slang, cannot synthesize p5_cpu" >&2; exit 1; fi
. scripts/core_sources.sh
export SLANG SRC="$(echo $P5_CPU_SRC)"
mkdir -p work/synth
# The large ones first. P5_SYNTH_JOBS: p5_core needs about 5 GB.
printf '%s\n' p5_core p5_fpu_trans p5_fpu p5_cpu p5_dcache p5_mmu p5_tlb p5_biu p5_apic p5_prefetch p5_btb p5_d1 p5_uop p5_agu p5_x86_alu p5_perf |
xargs -P "${P5_SYNTH_JOBS:-3}" -I M sh -c '
    # shellcheck disable=SC2086
    if yosys $SLANG -p "read_slang --keep-hierarchy --top M $SRC; hierarchy -top M; blackbox M %n
        synth -noshare -top M -run begin:fine; check -assert; tee -q -o work/synth/M.txt stat" > work/synth/M.log 2>&1
    then echo "synth M: PASS"
    else echo "synth M: FAIL (see work/synth/M.log)"; tail -5 work/synth/M.log; exit 1; fi'
