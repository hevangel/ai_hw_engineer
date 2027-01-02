# Pentium Pro control proofs

Run `bash scripts/run_formal.sh` with Yosys and the slang frontend. Set
`YOSYS=yowasp-yosys` for YoWASP. Pass unit names to select individual checks.
Logs go to `work/formal/`.

The script elaborates the production RTL at its default sizes with FORMAL
defined. It replaces flip-flop outputs with arbitrary values and uses SAT to
prove the assertions for every combination of current state and inputs.
Each run must report SUCCESS. These are single-cycle safety properties.
They do not establish reachability, eventual progress, multi-cycle ordering
or equivalence of the full processor to the ISA.

| Unit | Properties |
| --- | --- |
| [Alias table](../formal/p6_rat.svh) | The accepted prefix fits the input, ROB and memory buffers. All operands are available for renaming. A preceding full write supplies the next dependent operand's tag. A fault-marked portless operation ends the accepted prefix. Recovery and stalls block allocation. |
| [Reservation station](../formal/p6_rs.svh) | Simultaneously allocated slots are free, distinct and in range. No entry issues twice, while unready or during clear. |
| [Reorder buffer](../formal/p6_rob.svh) | Retirement is a prefix of occupied slots. Faults and replays exclude retirement. With a valid head, retired slots are complete and fault-free, taken branches retire first, and guarded updates wait for successful target checks. |

The sequential reference in `tb/tb_ooo.sv` checks value forwarding and
recovery over many cycles. Use `tb/test_protection.py` for architectural
checks that span the engine and the system sequencer.

## Transitions across a clock edge

Run `SEQUENTIAL=1 bash scripts/run_formal.sh` to keep the flip-flops and
unroll two samples. The first sample captures the old controls and tags
from arbitrary state. Assertions apply at the second sample. No reset
sequence or assumed input traffic is required. The combined regression
runs both modes.

- The [RAT](../formal/p6_rat_seq.svh) drops mappings on clear, blocks new
  allocation after restart or admission of a system operation until clear, and retains the waiting group's
  valid bits and tags under backpressure.
- The [RS](../formal/p6_rs_seq.svh) has no valid slots after reset or clear.
  Issued entries leave the station before their slots can be reused.
- The [ROB](../formal/p6_rob_seq.svh) empties on recovery and resets the
  head on reset. With a valid starting head, it advances by the number of
  retiring entries modulo the physical depth.

These are transition properties. They do not prove eventual retirement
or correct recovery over an arbitrary sequence of interacting units.

## Coupled engine

Run `bash scripts/prove_engine.sh` for the [engine checks](../formal/p6_ooo_seq.svh).
This run uses the production interconnect and three rename lanes with six
ROB entries and three reservation slots. The smaller arrays keep the
two-sample SAT run within memory. Reset or clear leaves an empty engine
with no retirement or issue. A system operation blocks subsequent rename.
On an ordinary advance, accepted tags match the old tail modulo the ROB
depth and free space accounts for simultaneous allocation and retirement.

Initial state is arbitrary. Pointer arithmetic requires in-range starting
pointers and the free-space check requires a valid occupancy. A clear
preserves the advancing head, so it need not repair an invalid initial
head. Reset must repair it. This run does not establish a full-size engine
proof or eventual forward progress.

## Bootstrap election

`bash scripts/prove_mp.sh` checks three instances of `p6_mp` over ten
samples starting at hardware reset. The [harness](../formal/mp.sv)
allows arbitrary sender order and idle clocks, with one atomic broadcast
per grant and all BIPIs preceding the FIPI. It can inject a broadcast
bus error on any clock. It independently tracks the first sender, the
set of completed senders and the final broadcast. The assertions require
the matching BSP role, pending requests, receiver acknowledgements,
simultaneous completion and sticky shutdown on failure. This is a bounded
safety check. It makes no progress guarantee for a stalled arbiter.

## INIT register retention

`bash scripts/prove_init.sh` runs a separate two-sample check of the
power-on ROB configuration with reset asserted. It leaves the initial
register contents and the type of reset unconstrained. Both cases must
reset the integer state, issue the EDX signature and empty the ROB.
Hardware reset clears the x87 operands and status. INIT preserves them.
The script restricts optimization to combinational logic so that tying
reset active cannot erase the arbitrary state before the first edge.

## Package identification

Run `bash scripts/prove_cpuid.sh` for the two supported L2 sizes.
The proof cuts sequential state, fixes the operation to CPUID and
checks all 128 result bits and the absence of a protection fault.
Leaf 0 checks the vendor and maximum leaf. Leaf 1 checks the selected
signature and supported features with the APIC disabled and enabled.
The leaf 2 result comes from Intel V2 table 11-10 and the first-member
example. The proof covers the MSR unit. The package reset test checks
that each build passes its actual size down to that unit.

## L2 instruction fetch admission

Run `bash scripts/prove_l2_admit.sh`. The [assertions](../formal/p6_l2_admit.svh)
check one transition from arbitrary state in the four-set L2 with all
five miss slots. The first sample records an expected priority bit at
each arbitration point. The second checks those bits after reset or
an ordinary update, plus the following combinational properties.

- L2 grants at most one lookup. An eligible snoop wins. If the instruction
  request remains valid after losing a lookup to data or eviction, its
  priority survives stalls and snoops. It wins the next non-snoop lookup
  when its line and miss slot are available.
- An eligible instruction miss must have a candidate on the bus port.
  When a data miss is accepted first, the next eligible selection must
  offer instruction tag 4. A stalled port preserves the priority bit.
  Every selected tag names a valid unsent miss with matching address and
  ownership, and cannot read the local writeback victim.

These bounds require eligible turns. The proof does not establish when
a way becomes free, when a blocking fill completes or how long the bus
may withhold acceptance. The integrated L2/bus bench separately exercises
retry, deferral and reordered returns.

## Split-transaction bus

Run `bash scripts/prove_bus.sh` for the [bus assertions](../formal/p6_bus_seq.svh)
at IOQ depths one and four. The first sample captures arbitrary state.
The second checks reset and the preservation of the following properties
from a legal state.

- Credits count queued and sent reads plus the writeback slot. Deferral
  releases one credit. Finishing a deferred reply releases no additional
  credit. A completed writeback and a read may free credits together.
- For each tag waiting to issue, count positions from the current
  read cursor to the tag, modulo five. This distance is zero to four.
  When the address register is free and no writeback needs its address,
  the tag is selected or its distance strictly decreases. Other clocks
  preserve the waiting tag's distance. Apply the same argument to the
  independent credit cursor for each failed deferred read on clocks
  with a free credit. Thus the fifth eligible turn must serve a tag
  that is still waiting. Arrivals and retries may use arbitrary tags.
  The bound begins inside the bus. It excludes L2 admission and
  requires enough eligible turns, with no intervening reset.
- A pending request keeps its ID, address and ownership bit until grant.
  A stalled data beat keeps its position, payload and intervention flag.
- An accepted writeback keeps its victim address and all 256 data bits
  until the fourth beat is accepted. Each beat matches the corresponding
  word of the line. The bus excludes new writebacks, snoops and reads of
  the victim for that interval.
- An occupied writeback slot has one to seven steps left. An older
  pending read address costs at most one step. Selecting the writeback
  and granting its address take two more, then four beats drain the line.
  Each clock decrements the count unless the required address grant or
  data acceptance is withheld. Reset cancels the obligation.
- All five read tags retain their accepted address and ownership bit
  through their final beat. A grant changes the selected queued tag to
  sent. A retry before data returns that tag to the queue. Each accepted
  word advances only its own count. The fourth word frees the slot.
  Data carries the response tag, shared bit and payload. The word index
  is the critical word offset XOR the number of earlier beats.
- Deferral preserves the miss slot until its response. A hard error
  retains the physical address and ownership request. A deferred error
  goes through credit reacquisition before new data can be accepted.

The transition check requires a valid L2 request ID when a read is
presented, and only permits snoop replies to outstanding probes. It
allows arbitrary grants, delays and read response codes. It proves
these invariants across one edge. The writeback bound follows by repeated
application of the step check. It excludes time waiting for external
handshakes, time before acceptance and the latency of unrelated reads.
