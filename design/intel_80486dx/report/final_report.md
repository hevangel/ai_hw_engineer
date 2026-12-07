# First Intel i486DX pipeline verification

The two reset ROM runs passed on Verilator 5.048.

- The normal ROM jumped from physical `FFFFFFF0h`, discarded a pending
  wrong-path fetch, and retired 35 instructions through HLT. Twelve
  NOPs and four dependent register ADDs retired on consecutive clocks.
- The instruction queue reached 32 bytes during a stalled load. The
  base-register dependency introduced one address-generation stall.
- The write buffer reached four entries, drained six writes in order,
  and the load after those writes returned the last stored value.
- The second ROM stopped on an unsupported instruction with the older
  retirements and faulting instruction pointer intact.

```sh
design/intel_80486dx/scripts/run_sim.sh
```

Yosys 0.52 synthesized and passed structural checks on the prefetch
queue and write-buffer modules.

```sh
for block in prefetch write_buffer; do
    yosys -p "read_verilog -sv design/intel_80486dx/src/intel_80486dx_$block.sv; synth -noabc -top intel_80486dx_$block; check -assert"
done
```

## Unified L1 verification

The integrated cache ROM retired 14 instructions. It read reset CR0
`60000000h`, enabled cache fills, and read an instruction-cache line
through the data port. The trace matched 16 external data read beats
across four fills and three enabled-byte write beats for two stores.
It exercised unaligned accesses, a cache-hit write-through, and a write
miss with no allocation. A second bench passed four-way tree
replacement, CD/NW, snoop, rejected final-beat KEN, and flush checks.

Yosys 0.52 passed hierarchy and structural checks on the L1 controller
with the shared tag and storage array.

```sh
yosys -p 'read_verilog -sv design/i486_reference/src/i486_reference_cache.sv design/intel_80486dx/src/intel_80486dx_l1.sv; hierarchy -check -top intel_80486dx_l1; proc; opt; check -assert'
```

The cached top exposes word transactions. Paging, architectural
exception delivery, x87, native pins, and historical boot workloads
remain to be qualified on this core.
