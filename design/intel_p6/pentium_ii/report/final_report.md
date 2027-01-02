# SL264 packed execution milestone

Run `YOSYS=yowasp-yosys bash scripts/run_all.sh` from this directory.
On x86-64 Linux with Verilator 5.054 and YoWASP Yosys 0.72 the following
checks passed together.

| Check | Observed result |
| --- | --- |
| Verilator lint | Clean with -Wall |
| Yosys SAT | Eight byte operations proven for arbitrary inputs, including valid |
| Native MMX | 201,564 directed and seeded vectors plus 524,288 exhaustive byte tests. All 725,852 results agreed |
| Opcode coverage | 44 recognized, 212 rejected with result zero |
| Generic synthesis | 20,285 cells before ABC mapping. Structural checks passed before and after synthesis |

The test assembles native instructions by mnemonic, uses MM0 and MM1
and runs EMMS after each result. The modern host checks packed results
only. Eight byte proofs use a ninth carry or sign bit to detect overflow
independently of the RTL's integer clamp. They cover PADDB, PSUBB,
PADDUSB, PSUBUSB, PADDSB, PSUBSB, PUNPCKLBW and PUNPCKHBW.

The combinational multiplier, shifter and output selection have no
timing constraint yet. No frequency, latency or area on silicon follows
from this generic cell count. The first milestone covered the ALU alone. See the [next steps](../plans/implementation_plan.md).

## MMX decode and physical x87 writeback

The same command now exercises the wrapper as well as the original ALU.
The host sequence starts with FLDPI and FLDZ, then uses MOVQ from MM7
to MM3, PADDB, a nonzero store and EMMS. All eight physical register
images, TOP and empty bits matched the native snapshots at each step.

| Check | Result |
| --- | --- |
| Opcode and ModR/M pairs | 65,536 checked, 12,608 accepted at this interface, including 256 ignored ModR/M values for EMMS |
| Memory descriptors | 8,832 load forms and 384 store forms |
| Immediate shifts | All 16,384 combinations of eight operations, eight destinations and 256 counts passed |
| Retirement | SAT safety proof passed alongside the eight byte proofs |
| Synthesis | 22,334 generic cells for the complete standalone unit, including the ALU, with no structural errors |

The original 725,852 ALU comparisons still pass. The execution bench
provides operands directly and applies write enables to a test register
image. Memory descriptors do not establish bus or page-fault behavior.
The core tests below exercise the integrated path.

## Integrated MMX execution

The PENTIUM_II build executes MMX binaries through P6 instruction fetch,
decode, the reorder buffer and the system sequencer. The sequencer
drains older work, reads mapped x87 operands and commits the result
after any required memory transfer. This prioritizes correctness over
throughput. There is no new parallel MMX issue port.

| Check | Result |
| --- | --- |
| Unicorn lockstep | 14 images passed. All 44 packed operations ran with register and memory operands across eight seeds. The shift image completed 241 instructions. The FXCH redirect image had one misprediction. |
| Protected mode | 12 self-checking images passed. Coverage includes CR0.EM and TS, pending #MF, rejected forms, FNSAVE/FRSTOR, ring 3 #AC, page faults and low unpack at a page boundary. |
| Shared protection suite | 313 directed programs passed on the MMX build. The default Pro configuration also passed core lint. |
| Historical software | The FreeDOS loader, kernel and FreeCOM fixtures passed. VER returned to the prompt after 2,288,474 instructions and 5,841,836 clocks in core lockstep. |
| Integrated synthesis checks | Yosys with slang elaborated p6_front and p6_sys with MMX enabled, checked for latches and reported zero structural problems. The serial x87 math assist is a black box in the system check. |

A first implementation wrote part of a MOVQ at 6FFCh before faulting
on the missing page at 7000h. The split-store handler detected the
damaged sentinel and failed. Probing translation before the first
transfer fixed it. The test now reaches its success HLT after 437
clocks. The low-unpack test separately checks that a four-byte operand
at the same address succeeds before a subsequent MOVQ raises #PF.

FreeDOS exercises compatibility through the shared core with a test
BIOS. It provides no evidence of MMX dispatch or SL264 cartridge boot.
That first integration retained the Pro identity and cache sizes. The current
performance counters omit sequencer work from some micro-op counts.
No Pentium II timing claim follows from these clock counts. Unit proofs
do not prove the full pipeline or concurrent page-table changes.

## SL264 identity and cache capacity

The member build now selects 0633h at reset and in CPUID.1. Software
can discover MMX through EDX bit 23. SEP was clear at this milestone. Leaf 2 returns
0C040843h in EDX, matching Intel AP-485 table 9. The instruction
cache now has 128 sets. The data cache now has four ways in each
of its 128 sets. Each L1 holds 16 KiB. Both integrated benches select
512 KiB L2 by default. The Pro keeps a 64-set instruction cache,
two-way data cache, 0617h identity and 256 KiB default L2.

| Check | Result |
| --- | --- |
| Formal identification | Three SL264 checks passed for leaf 1 with APIC off/on and leaf 2. All eight Pro identification checks also passed. |
| Package reset | The bootstrap ROM checked EDX, CPUID, packed addition and EMMS before reaching its expected stop at 4,554 clocks. AP startup verified the signature at vector 81h and completed in 4,152 clocks. |
| Instruction capacity | All 512 lines survived simultaneous placement. Both halves of every line matched, and targeted snoop and full flush passed. |
| Core | All 26 integrated MMX images and 314 protection programs passed. The test of four dirty lines in set 127 completed in 17,804 clocks including two flushes. |
| Memory order and data cache | Six runs per member, 200,000 micro-ops each, passed against sequential memory. Three per member included a competing agent. |
| Negative controls | The Pro signature and wrong L1 descriptors each prevented reset ROM completion at the expected I/O count. |
| Structural checks | Both core builds passed lint. Yosys checked the SL264 front end, system sequencer, memory-order buffer and instruction cache with zero structural problems. The separate math assist remains a black box. |

The 6,000-clock Pro cache-maintenance timeout expired on SL264. Its
L2 flush takes two clocks per set even without dirty data, plus the
L1 scan and any writeback stalls. The SL264 maintenance tests now allow
12,000 clocks between retirements. The Pro limit remains unchanged.

These capacity and functional checks at `90d0a468` used full-rate
L2 and the shared package transaction handshakes.
The reported clocks cannot predict the throughput of a physical SL264.

### FreeDOS on the SL264 configuration at `90d0a468`

The loader, kernel and FreeCOM passed in core lockstep. The shell
retired 2,288,474 instructions in 5,810,837 clocks. The first package
run reached the correct second prompt with zero external writebacks,
failing the bench's writeback requirement. The SL264 test BIOS now
issues WBINVD after matching the second prompt. With that explicit
cleanup, the package reached the expected HLT in 5,925,988 clocks
with 12,615 line reads and 6,609 writebacks. This includes the cost
of flushing dirty lines. The unmodified Pro reset, cache discovery
and both shell ROMs remained byte-identical to the preceding revision.

The results above come from running the component scripts separately.
Use `scripts/run_all.sh` to run them in sequence. The separate Pro
CPUID checks use `../pentium_pro/scripts/prove_cpuid.sh`.

## SL264 package clock ratios

L2 now advances every other core clock. The external bus samples
transactions twice in seven core clocks. The bus queue can still
arbitrate internally each core clock. An odd-edge fill waits one
clock for L2, and snoop completion waits for a bus sample. The phase
choice is an assumption. The core-only fixture retains full-rate L2.

The reset script passed 55 positive runs and two negative controls.

| Test | Observation |
| --- | --- |
| Startup | Bootstrap completed in 8,766 clocks and AP startup in 8,265. |
| Retried and deferred fetch | Two stalled reissue ticks, 15 probe wait ticks, one clean hit and 20 beats on each clock parity. The ROM reached the same stop in 8,787 clocks. |
| Locked updates | Eight write-back cases covered one or two lines. The uncached atomic ROM also passed. Both hard-error paths requested the faulting address twice. |
| Dirty victim | The four original stores fit in L1. Four loads to the same L1 set and distinct L2 sets displaced them. The locked update then forced four beats from 26000h and blocked the probe for 15 bus ticks. |
| Mixed memory | All 40 cases passed across four memory types and both operand halves. The late responses arrived after victim drain. The other pressure cases stalled direct and writeback traffic together. |
| FreeDOS from RESET | FreeCOM returned after VER. After WBINVD the success HLT occurred at EIP 2CDh in 6,190,883 clocks with 12,614 line reads, 6,609 writebacks and 8,805 stalled writeback ticks. |

The two-step L2 proof checked arbitrary enable states and arbitration.
Pro package lint, the coupled L2/bus test, admission test and seed 1
of the randomized L2 test passed. This revision used focused component
tests. The clock ratios do not establish measured silicon latencies,
pin-level behavior, or timing closure.

The SL264 package built with the reset script's warning settings.
An additional strict lint of the core-only testbench reported 16 open
pins and seven unused signals in `tb_core.sv`. It passed with those two
warning classes disabled. The core lockstep suite was not rerun here.

## SL264 fast system calls

AP-485 section 3.5 permits SEP on model 3 stepping 3. The SL264
configuration reports leaf 1 EDX 0080F9F9h with APIC disabled and
0080FBF9h with APIC enabled. The Pro feature masks remain unchanged.
SYSENTER and SYSEXIT drain older stores, check privilege and selectors,
then replace CS, SS, ESP and EIP without a descriptor fetch or stack
frame. The three entry registers use the existing privileged MSR path.

The package passed 55 positive checks and both negative controls. The
expanded discovery ROM went from ring zero to ring three and back.
It reached EIP F01F4h at 8,850 clocks. The stressed run reached that
address at 8,892 clocks with 28 beats on each clock parity. The CPU
identity, cache and MMX checks remain in the ROM.

All 24 access checks across the three registers, four privilege levels
and two MSR operations passed. The member formal checks and both
Pro CPUID configurations passed. Verilator core lint and the 26 MMX
images passed. Yosys structural checks passed for the system sequencer,
front end, memory-order buffer and instruction cache with the math
assist black-boxed. These checks do not establish C0 errata behavior
or hardware timing. INIT retention and reserved-bit handling remain
model assumptions.

All 329 protection images passed. The 15 new cases cover reset MSR
values and readback, a ring-three round trip with CS/SS outside the
GDT, flag and stack checks, entry from VM86, both real-mode faults,
zero and RPL-only selectors, both LOCK encodings, three CPL 3 denials
and last-branch recording. The round trip completed in 294 core clocks.
These are self-checking guest images, independent of host SEP behavior.

The package FreeDOS boot returned to FreeCOM after VER and reached
the expected HLT after WBINVD. Counts matched the preceding revision
at 6,190,883 clocks, 12,614 line reads, 6,609 writebacks and 8,805
stalled writeback ticks. This compatibility workload does not use SEP.

## Renamed MMX register execution at `85509063`

Register instructions now use the existing alias table and 80-bit
result buses. Each decoder passes the updated x87 TOP, map and tags
to the next decoder. The ROB commits each surviving instruction's
state in order. Register-source dependencies use the existing bypass
paths, including MOVD transfers between MMX and integer registers.
Memory forms still use the system sequencer.

The same 146-instruction program ran on the serialized simulator at
`127b1a5c` and the updated simulator with seed 423. It starts with eight
MOVD instructions after loading EAX, runs two independent chains of
64 packed operations each, stores the eight results and executes EMMS.
Both runs passed Unicorn comparison and had 19 misses.

| Workload | Core clocks | Clocks issuing MMX on both ports |
| --- | ---: | ---: |
| Serialized baseline | 2,330 | 0 by construction |
| Renamed register forms | 517 | 59 |
| Alias stream, seed 11 | 2,100 | 97 |
| Alias stream, seed 29 | 2,251 | 91 |
| Alias stream, seed 71 | 2,168 | 89 |

The counter samples the reservation station outputs, including
speculative issue. It does not count retirement. The simulated
reduction applies to this workload. Multiply uses the simple ALU
latency and the port choices are assumptions. Neither the counts nor
the resulting ratio predict silicon performance.

All 33 integrated images passed. These included a pending #MF that
prevented MOVD from writing EBX, and a mispredicted branch that
discarded both a register write and EMMS. The 57 package checks also
passed. The reset ROM reached F01F4h at 8,808 clocks, or 8,871 with
retry and deferral. Core lint passed for both family members.

Both decoder widths passed the combinational rename proof. It checks
acceptance, source dependencies, destination, pending-error checks and
tag updates with arbitrary slot maps. The proof does not cover issue
or retirement over time. Yosys structural checks passed on the ALU,
front end, system sequencer, memory-order buffer and instruction cache.
The SL264 protection suite passed all 329 images.

The package boot of FreeDOS reached the prompt after VER and stopped
after WBINVD at EIP 2CDh. It took 6,190,883 clocks, 12,614 line reads
and 6,609 writebacks with 8,805 stalled writeback ticks. These are
component runs. The full historical core suite was not repeated.

## Queued MMX memory execution at `37bb0951`

The SL264 decoder now expands memory instructions into three micro-ops.
A guard checks pending x87 errors before a device access can reach the
head of the queue. Loads write a renamed FT0 for the packed operation.
Stores use separate address and data operations with the mapped MM
source. Only the last micro-op publishes the new x87 tag state.
MOVD and the three low unpacks access four bytes. Other MMX memory
forms access eight. This removes the serial MMX path from p6_sys.

All 21 Unicorn comparisons and 14 self-checking images passed. A late
store address aliases a younger load in one test. Another redirects
around a wrong-path store and memory PXOR. These check architectural
results. They do not distinguish forwarding from replay or stalling.

| Core workload | Clocks at `85509063` | Queued clocks |
| --- | ---: | ---: |
| Two independent chains, 146 instructions | 517 | 327 |
| Packed seeds 423 through 430, 265 instructions each, total | 52,284 | 9,409 |
| Shift image, 241 instructions | 5,072 | 1,191 |

Both versions issued two MMX operations on 59 clocks in the two-chain
test. Miss counts changed from 19 to 18 in that test. These measurements
describe the core simulator and do not predict original cartridge timing.

All 341 SL264 protection images passed. Twelve new cases cover split
uncacheable transfers, peer invalidation, missing and read-only upper
pages, repeated page faults followed by repair and restart, four-byte
reads at a page boundary and pending #MF before device loads and stores.
The repeated-fault handler checked the old MM1 on both faults.

The reset ROM now stores, adds from memory and reloads a split MOVQ.
All 57 package checks passed. Normal and stressed runs reached F020Dh
in 8,892 and 8,934 clocks. Both member configurations passed core lint.
All three decoder proofs passed, including memory operand routing and
width for ModR/M mod=10 with arbitrary slot maps. These are combinational
checks. Yosys structural checks passed for the ALU, front end, system
sequencer, memory-order buffer and instruction cache with the math
assist black-boxed.

FreeDOS returned to the second FreeCOM prompt after VER. WBINVD
completed at EIP 2CDh after 6,190,883 clocks with 12,614 line reads,
6,609 writebacks and 8,805 stall ticks, matching the previous run.
These were component runs. The complete historical suite was not
repeated. Concurrent remapping, memory-type changes and interrupts
during split replay still need directed tests.

## Interrupts during split MOVQ restart

Six new protected-mode images start a load or store at 6FFCh with
page 7 missing. The handler checks the fault code, CR2 and saved EIP,
maps the two pages to C000h and D000h, executes INVLPG on both and
returns to 4080h. The following checks passed.

- For WB to UC, the handler sees the original low sentinel before
  remapping. The bench requests a snoop after the first UC grant and
  pulses NMI for one clock or holds INTR through a delayed acknowledge.
  The handler checks saved IF and EIP 4087h, then skips a two-byte
  loop. The bench requires exactly one hardware interrupt.
- For UC to WB, the guest checks the low dword through a second
  mapping of the new WB frame. Only the upper page uses direct grants.
- Each image checks both halves of the loaded value or store readback
  and the ordered list of direct accesses including byte enables.
  The six images ran with default timing and seeds 423 through 438.

The protection suite passed 347 images in 443 runs. All 35 integrated
programs passed with the updated bench. These are core simulation
checks. They change the mapping between attempts. They do not cover
concurrent translation changes during an active transfer or establish
atomicity against an external observer. No processor RTL changed.

Two manual negative controls failed as expected. Suppressing NMI
left the guest in the spin loop at the 3,000-clock limit. Changing
the handler's expected EIP to 4086h caused failure at clock 618.
