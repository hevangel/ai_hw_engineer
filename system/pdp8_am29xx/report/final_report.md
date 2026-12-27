# Verification report — PDP-8 Am29xx reconstruction

Date: 2026-11-04. Toolchain: Verilator 5.052, Yosys 0.69, Python 3.13, inside
the repository's `ai-hw-engineer` image.

## 1. What exists

| File | Role |
| --- | --- |
| `src/pdp8_microcode.asm` | Microprogram source (87 microinstructions) |
| `scripts/gen_microcode.py` | Microassembler, field definitions, listing |
| `src/pdp8_ucode.sv` | Generated control store (do not edit) |
| `src/pdp8_sequencer.sv` | Am2910 adapter, CI convention and micro-PC mirror |
| `src/pdp8_cpu.sv` | Three Am2901 slices, external registers, gating, console path |
| `src/pdp8_core.sv` | 4096 x 12 core memory |
| `src/pdp8_console.sv` | Devices 01-04, flags, interrupt request |
| `src/pdp8_panel.sv` | Front-panel keys, lamps, examine/deposit walk |
| `src/pdp8_top.sv` | Board-level wiring |
| `tb/tb_seq.sv` | Sequencer unit test |
| `tb/tb_top.sv` | Program runner with per-instruction trace |
| `tb/tb_panel.sv` | Panel and interrupt sequence |
| `scripts/pdp8_ref.py` | Independent instruction-set model (oracle) |
| `scripts/run_isa_tests.py` | Test generator and trace comparator |
| `host/simulator.cpp`, `host/server.py`, `host/web/` | Web front panel |

## 2. Commands and results

```
$ sh scripts/run_all.sh
== Microcode
assembled 87 microinstructions, 43 labels
== Build
PASS: models built
== Instruction-set agreement (RTL vs independent ISS)
opr_group1       PASS  (1537 instructions)
opr_group2       PASS  (865 instructions)
addressing       PASS  (35 instructions)
control          PASS  (20 instructions)
random_000..039  PASS  (45-50 instructions each)
console_print    PASS  tty=b'HI'
console_echo     PASS  tty=b'Z'
reader_fetch     PASS
47 passed, 0 failed
== Front panel and interrupt
PASS: panel store/examine/start/step and interrupt
== Synthesis
Synthesis OK
PASS: PDP-8 reconstruction verification complete
```

Synthesis (generic gate mapping with `abc`, core memory as an external
interface): **4,829 LUT4 cells, 216 latches (the slice register file) and 319
flip-flops, 5,365 cells in total**, plus the black-boxed 4K memory.

Sequencer unit test, executed while bringing the design up:

```
$ ./work/seq/Vtb_seq
PASS: sequencer jump/call/return order
```

## 3. Evidence interpretation

- The instruction-set tests compare **PC, AC and LINK at every instruction
  boundary** against a model written from DEC/SIMH documentation. A mismatch in
  a single micro-operation, carry, skip or addressing mode fails the test.
  The exhaustive operate runs cover 256 group-1 encodings from two states and
  64 group-2 encodings from three states.
- The panel test drives the real key/switch path, including the DEPOSIT walk,
  EXAMINE read-back, single-step boundaries and interrupt entry. It confirms
  the saved return address in location 0 and the handler's punch output.
- Everything above is RTL behaviour; no result in this report comes from a
  behavioural substitute for the CPU.

## 4. Known limitations and unverified behaviour

These are recorded rather than hidden:

1. **FOCAL, 1969 and the Lunar Module game run against SIMH.**
   `scripts/run_focal.py` loads DEC's DEC-08-AJAE-PD tape (FOCAL, 1969 with
   4K INIT) on the RTL with the binary loader's two sections. It answers the
   initial dialogue, types the DEC-08-XJFA-D *Lunar Module* listing
   (`tests/focal/lunar.fc`), lists it and plays one game. The same typist
   drives SIMH through its Telnet console. The RTL's 6,278 printed
   characters equal SIMH's and end at FOCAL's prompt. The game reproduces
   the sample run DEC printed with the listing (on the Moon at 191.27 s,
   9.44 M.P.H., 550 lbs left). Two notes:
   - SIMH's Teletype prints nothing for NUL and most control characters,
     and FOCAL prints one NUL at start-up, so the comparison drops those
     characters from the RTL's raw output.
   - The typist waits for each prompt and types one character per 500,000
     bench cycles (A14). With 2,000 cycles between characters, FOCAL's
     initial dialogue rejected the input ("N?11.35 @ 10.40"). The bench
     does not model keyboard overrun, so this was not traced further; a
     real ten-character-a-second Teletype cannot type that fast.

   The paper-tape loader and FOCAL's console code are thereby exercised by
   real software. `scripts/test_loaders.py` also boots the loader chain the
   way an operator did: the RIM loader for each reader is placed at
   7756-7775. It reads DEC's binary loader tape (DEC-08-LBAA-PM, 5/10/67),
   and that loader reads FOCAL's first section and halts with AC 0. This
   runs once through the ASR-33 low-speed reader (keyboard device 03) and
   once through the high-speed reader (device 01). Both loads equal SIMH's
   memory in 0000-7577: 2,985 nonzero words, none different.
   `scripts/test_punch.py` closes the loop through the ASR-33 punch. DEC's
   Binary Punch-Teletype (DEC-08-YX1A-PB, 10/1/69) is loaded with the binary
   loader and punches FOCAL's 0200-3777 through the teleprinter. The
   operator's switch settings at its three halts come from the bench's new
   `+swseq`. The 4,121 frames equal SIMH's, except the last trailer frame:
   SIMH sends a character when its output completes, and the program halts
   right after its last TLS. The binary loader reads the tape back through
   the low-speed reader into a cleared block, halts with AC 0, and the block
   is identical. The tape starts with one null, punched by the program's
   first TLS, ahead of the leader. DEC's loader takes it as data and halts
   with a checksum error. SIMH's loader does the same with that tape, so it
   is the loader's behaviour, and the test reads the tape from its leader,
   as an operator would load it. Blanks inside the listing's quoted strings are estimated
   (A15).
2. **MAINDEC-8E D0AB/D0BB/D0DB/D0EB/D0FC/D0GC pass** (D0CC runs for hours even in SIMH, so the regression checks its first 60,000 instructions in lockstep; a one-off full run of 1,132,843,121 instructions halted at 04561 with AC, link and all 4K words of memory equal to SIMH; halt at the expected
   address and match SIMH instruction by instruction. D0FC, the last one added, found the teleprinter flag set at
   power-on; failure note 2026-12-24). Agreement with SIMH is not the
   same as agreement with the hardware. The assumption ledger in the
   specification lists every behaviour where only one external source pins the
   answer.
3. **No EAE.** Group 3 implements CLA/MQA/MQL/SWP only; BSW and the processor
   IOTs were added because the diagnostics use them. This means this reconstruction cannot run software that requires
   the EAE.
4. **Not cycle accurate.** A memory-reference instruction takes roughly 12-18
   clock cycles in this microcode; the original takes two or three memory
   cycles. Character timing is instantaneous.
5. **The interrupt test is directed, not exhaustive.** Nested interrupts,
   interrupts during the defer state and device-flag races are not covered.
6. **The 2901/2910 models are reused from `design/amd_am29xx`.** Their
   correctness is established by their own specifications, formal proofs and
   tests, not by this system's tests. This system adds the observation that
   three cascaded slices reproduce the PDP-8 arithmetic across 47 tests.
7. **The front panel is functional, not physical.** One switch register instead
   of separate address/data rows; no switch bounce, no lamp driver delays.
8. **No formal properties for the system.** `formal/` is empty; the reused
   chip models carry their own proofs.
9. **TC08 DECtape: 12b format.** `test_dt8.py` matches SIMH on core
   memory, the tape image and the poll count of every DTSF wait (so event timing
   agrees to the instruction) across search, write, reverse read, a direction
   change and read-all through block headers, trailers and the checksum.
   `test_dt8_units.py` attaches units 0-2 with distinct images (unit 2
   write-locked) and matches SIMH on memory, all three tapes and status B after:
   a read on unit 1, deselecting unit 1 at speed so it runs off the reel and
   detaches, a read on unit 0, then selecting the detached unit, writing the
   locked unit, selecting unattached unit 3 (all select errors, 4400) and a read
   on unit 2, then CAF with unit 0 at speed and unit 2 deselected at speed:
   status A and B read zero, both units decelerate (unit 2 stays attached) and
   the next block each finds afterwards matches SIMH. The test requires both
   simulators to stop at the program's final HLT (see the failure note
   2026-12-14 on an earlier version that ran to the tape end). CAF sweeps the
   eight units one per clock with the time of the CAF while the processor is
   held at its boundary. Each unit keeps its own motion state and position; when several
   tape events fall due together the lowest unit is served first (ASSUMPTION
   A13). The 18b/16b formats and memory fields above 0 are not modelled. A
   read-all in reverse stores the 12-bit word of the reverse checksum; SIMH keeps
   16 bits in its core array there. Each unit's position update (dt_setpos)
   needs dividers. The controller computes that distance once for each unit it
   loads (the old and new unit of an IOT and the unit of a tape event), in a
   small module of its own (`pdp8_dt_dist`), instead of at every call site;
   with the dividers inside the controller, Yosys 0.33's resource-sharing pass
   ran out of memory. The controller is 117,086 generic cells plus 3 x 20,819
   for the distance modules, of the system's 250,099, mostly the eight units'
   32-bit position and timer registers and their multiplexers.
10. **IOT read latches were OR-ed from every device.** The top level now passes a
   device's read latch to the accumulator only while that device asserts its data
   enable; before, a stale RK8E/RX8E/TM8E latch could leak into a later read.

### Synthesis note

Yosys 0.33 used to stop while elaborating `amd_am2901.sv` ("No latch inferred
... mem2reg" on the `always_latch` register file). The shared Am2901 now reads
its register file through combinational assigns and latches only the read
data, which 0.33 handles; the chip's own simulation (98,304 cases) and lint are
unchanged. With that fix `scripts/run_synth.sh` completes for the whole system
with every peripheral: **250,099 cells, 216 latch bits** (the three slices'
A/B latches), `check -assert` clean.

## 5. Reproduction

```
docker run --rm -v "$PWD:/repo" -w /repo ai-hw-engineer:latest \
  sh system/pdp8_am29xx/scripts/run_all.sh
```

or, for the web panel:

```
sh system/pdp8_am29xx/scripts/build.sh
PDP8_PORT=8099 python3 system/pdp8_am29xx/host/server.py
# open http://localhost:8099/?run=1
```
