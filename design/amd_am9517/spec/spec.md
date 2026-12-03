# AMD Am9517 / Am9517A specification

Specification precedes RTL. Primary sources are the 1979 AMD Designer's Guide
PDF245–260 (datasheet) and PDF297–316 (application brief) for the original
Am9517, and the 1980 AMD MOS LSI Data Book (bitsavers trailing-edge, PDF pages
354–367 in the hosted scan) for the Am9517A. The implementation provides an
explicit revision selection: `REV_A=0` preserves the original Am9517 contract;
`REV_A=1` selects the Am9517A revision and is qualified independently. This
targets documented AMD behavior rather than silently importing an unrelated
Intel 8237A contract.
The existing Intel 8237A design is a reusable implementation starting point;
the AMD register map, grant-time arbitration and pin/reset behavior are audited
independently against original documentation before reuse.

## Digital interface

Four channels provide current/base 16-bit address and count registers, six-bit
mode, masks, software requests, fixed/rotating priority, demand/single/block/
cascade service, read/write/verify, autoinitialization, increment/decrement,
READY waits, compressed/extended write timing and external/internal EOP.
Channels0/1 support memory copying/filling; source software requests initiate
copies and destination count terminates them. Cascading forwards DACK/HREQ
without driving address or transfer strobes.

The original RESET pin is active HIGH and asynchronous. Other inputs use the
single sampling clock; separated bus data/OE and strobes replace bidirectional
pins. CPU register reads and writes commit once on the trailing (rising) edge of
`ior_n`/`iow_n` while `hlda` is low, matching DS80 7-136 ("Write operations by
the CPU to the Am9517A require a rising WR edge following each data byte
transfer") so multi-clock CPU strobes do not repeat writes or double-toggle the
byte pointer. HACK is the original hold-acknowledgment input (named `hlda` at
the functional port). A full 16-bit address and a one-edge `transfer_valid`
commit are conveniences; systems supply native high-byte latches/data routing.
Propagation delays, internal multi-phase clocks and physical setup/hold margins
are outside this digital reconstruction. Verify ignores READY (assumption A8);
real transfer paths wait at S3/SW/S4.

## Original AMD programming and arbitration

Address/count offsets0–7 share one global low/high byte pointer. Writes update
base/current simultaneously; reads return current only. Offset8 reads status
and writes command;9 writes software request;A writes one mask bit;B writes a
mode;C clears byte pointer;D reads Temporary/writes Master Clear;F writes all
four mask bits. Original Figure13 at PDF306 and DS80 Figure 4 both explicitly
mark **E write illegal**. Do not import Intel's clear-all-masks command at E.
Undefined accesses use the explicit deterministic adapter below rather than a
guessed physical read value.

Command bits: memory-copy enable0, source hold1, master disable2, compressed3,
rotation4, extended-write5, active-low DREQ6, active-high DACK7. The original
application Figure15 reverses the printed source-hold labels, while its adjacent
prose and the datasheet PDF250 explicitly say bit1=1 inhibits source address
change. Follow that consistent prose/datasheet, documenting the diagram error.
Mode bits match channel1:0, type3:2, auto4, decrement5 and service7:6.

Status high bits (7:4) reflect normalized hardware **DREQ inputs** independent
of mask bits or software requests (APP79 5-32 / PDF306: "The four high-order
bits of the status register indicate the state of the four DREQ inputs. An
active level at DREQ, independent of the programmed DREQ polarity, sets the
status bit corresponding to the channel requesting service."). Both DS79 and
DS80 print the identical status sentence ("Bits 4-7 are set whenever their
corresponding channel is requesting service."), so bits 7:4 reflect normalized
DREQ inputs for both `REV_A=0` and `REV_A=1`. Sticky low bits record
internal/external EOP and clear on read. Software requests are nonmaskable but
require block mode (original datasheet PDF250). In memory-copy mode source
hardware DREQ does not initiate a copy; software channel0 does.

Original PDF307 specifies arbitration as the first action on receipt of HACK.
Resolve the currently eligible highest-priority channel at that grant, allowing
a higher-priority request arriving during the hold wait to win. Original PDF309
allows programming whenever HACK is inactive, including while HREQ is active.
Master disable inhibits HREQ, and programming may change pending eligibility.
The CPU must not program registers while asserting HACK.

## Counts, data movement and reset

Normal transfers update the current address modulo65536 and decrement count.
The 1979 and 1980 AMD documents state different word-count conventions:
- **1979 Am9517 (DS79, Current Word Count Register):** "This register holds the
  number of transfers to be performed." **APP79 5-37**, describing STUP line 58
  (`MVI A,7FH`), states: "The number of bytes to be transferred is 007F hex."
  APP79 also states single-mode transfers continue "as long as word count is
  greater than zero".
- **1980 Am9517A (DS80 7-139):** "This register should be programmed with, and
  will return on a CPU read, a value one less than the number of words to be
  transferred." and "the contents of the Word Count register will be FFFF (hex)
  following an internally generated EOP."

Because no physical original-Am9517 chip measurement separates whether DS80
records a documentation correction or a silicon change, this model follows
DS80's N-1 programming and underflow-to-FFFFh convention (including FFFFh for
65,536 transfers) for both `REV_A=0` and `REV_A=1` (assumption A5). Completion
sets status, clears requests, emits internal EOP and masks non-auto channels;
auto channels reload their base address/count instead. Demand pause retains
current values; single service relinquishes the bus after each byte; block
continues after DREQ falls. No selected transfer may begin before HACK or
commit without it.

Memory copy uses two four-clock halves and Temporary data; destination TC
controls termination. Source hold inhibits address advancement, not source count.
The original brief recommends equal source/destination counts but does not
fully specify unequal source-count behavior. Retain the compatible Intersil
82C37A clarification as assumption A3 rather than claiming it is explicit AMD
silicon behavior. External EOP during source is retained until destination
completion; its source reload is phase-qualified (assumption A4).

RESET and Master Clear reset control/status/pointer, mask all channels, clear
Temporary and abort service. Address/count/mode programming is unspecified on
hardware reset; this model initializes it deterministically. Master Clear
preserves channel programming. Original asynchronous RESET immediately clears
control and disables all bus outputs; Master Clear is a synchronous CPU access.

## Assumption ledger

- **A1:** Illegal reads leave data undriven with zero convenience data; illegal
  writes, including E, do nothing. Simultaneous CPU strobes have no effect.
- **A2:** Hardware reset clears otherwise unspecified channel programming;
  Master Clear preserves it. Software must initialize modes before service.
- **A3:** Memory-copy source count/reload follows the compatible Intersil 82C37A
  clarification, not an asserted original AMD detail. Equal/unequal counts and
  phase termination must be tested explicitly.
- **A4:** A source-half EOP finishes the current byte before ownership release;
  source reload remains phase-qualified. Dedicated phase tests pin this adapter.
- **A5:** Both `REV_A=0` and `REV_A=1` implement the DS80 7-139 word-count
  convention (program N-1 for N transfers; internally generated EOP leaves
  FFFFh in the current word count register). DS79 ("This register holds the
  number of transfers to be performed") and APP79 5-37 ("The number of bytes to
  be transferred is 007F hex"; single-mode continues "as long as word count is
  greater than zero") describe count N, while DS80 specifies N-1 and FFFFh;
  without physical original-Am9517 silicon evidence separating a documentation
  correction from a silicon change, the model follows DS80 for both parts.
  Original STUP object code is tested verbatim, including its literal count 07
  rather than silently changing it to the conflicting printed operand 7F.
- **A6:** A request withdrawn/masked/disabled before HACK produces no phantom
  transfer; the controller cancels a now-empty wait and re-resolves valid grants.
- **A7:** READY and most controls are sampled at rising edges instead of the
  physical falling-edge/multi-phase timing. Separate commit signals define the
  functional memory/peripheral boundary and avoid repeated writes under waits.
- **A8:** Verify transfers ignore READY (neither DS79 nor DS80 states whether
  READY gates verify transfers; both state only that read/write control lines
  remain inactive). Retained from the compatible controller model and covered
  by explicit verify-with-READY-low tests and formal covers.

Inline ASSUMPTION comments and original-software/integration evidence are
required before sign-off. No undocumented behavior is silently inherited.

## Validation evidence for assumptions

A1 is checked by undefined-offset and simultaneous-strobe tests, including E
while a masked hardware request is asserted. A2 is exercised by original STUP's
Master Clear and original SDMA programming/readback, reset-register and off-edge
reset tests. A3/A4 are pinned by equal/unequal source counts, copy/fill, source-
and destination-phase EOP tests; the originals do not resolve the remaining
physical source-count uncertainty. A5 is exercised by both original programs,
including STUP's literal 07, and exact 4-transfer/FFFFh and 65,536-transfer
sequences under both `REV_A=0` and `REV_A=1`. A6 is checked by late-priority
and pending disable/programming scenarios. A7 is used by original software with
the actual CPU HOLD/HACK exchange, READY waits, and a real two-controller/
seven-channel cascade with an external address latch. A8 is checked by native
verify-mode tests with READY held low and by formal cover reachability.
Software compatibility validates these functional conventions without claiming
physical-chip measurements of undocumented behavior.


## Am9517A revision (REV_A=1)

Source: 1980 AMD MOS LSI Data Book, bitsavers trailing-edge mirror
`http://bitsavers.trailing-edge.com/components/amd/_dataBooks/1980_AMD_MOS_LSI_Data_Book.pdf`,
Am9517A Multimode DMA Controller section (printed pages 7-135 to 7-141).

`amd_am9517` exposes `parameter bit REV_A = 1'b0`. `REV_A=0` selects the
original Am9517 contract above. `REV_A=1` selects the Am9517A revision
documented by DS80 and is qualified independently.

### Documented Am9517A differences implemented

- **Demand mode with autoinitialize requires a new active-going DREQ edge
  (DS80 7-138):** "Autoinitialization will occur following a TC or EOP at the
  end of service. Following Autoinitialization, an active-going DREQ edge is
  required to start new DMA service." For `REV_A=1`, completing a demand-mode
  autoinitialized transfer while `hardware_request[ch]` is active sets a
  per-channel edge-wait flag (`demand_wait_edge_q[ch]`) that inhibits new
  hardware eligibility until `hardware_request[ch]` goes inactive and then
  returns active. DS79 does not state this edge requirement ("the DMA service
  is re-established by means of a DREQ"), so `REV_A=0` retains level-restarted
  behavior.

### Am9517A shared rules and limits

- **Status request bits (bits 7:4 on read of offset 8):** DS80 7-141 prints the
  same sentence as DS79 ("Bits 4-7 are set whenever their corresponding channel
  is requesting service."), and APP79 5-32 clarifies that bits 7:4 indicate the
  normalized DREQ inputs independent of mask bits or software requests (also
  matching MAME's `am9517a.cpp`). Both `REV_A=0` and `REV_A=1` return
  `{hardware_request, status_q}`.
- **Word-count convention:** DS80 7-139 specifies N-1 programming and FFFFh
  after internally generated EOP. Per assumption A5, both revisions follow DS80.
- **CPU strobe edge semantics:** DS80 7-136 requires a rising WR edge per data
  byte transfer. Both revisions commit CPU reads and writes once on the
  trailing strobe edge regardless of strobe width.
- **Register map:** DS79 Figure 13 and DS80 Figure 4 both mark offset E write
  illegal; no Clear-Mask-Register command is implemented for either revision.
- **Evidence scope:** `REV_A=1` is verified by strict Verilator lint, dedicated
  SBY formal tasks (`bmc_a`, `prove_a`, `cover_a` with `chparam -set REV_A 1`),
  the shared `tb_top` native regression compiled with `-GREV_A=1`, directed
  Am9517A tests in `tb/tb_top_a.sv` (Verilator and xezim), and Yosys generic
  synthesis (`chparam -set REV_A 1`). Original Am9517 firmware/cascade/UVM/
  coverage regressions remain the evidence for `REV_A=0`.
