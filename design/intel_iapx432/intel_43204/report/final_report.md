# Report: intel_43204

**The complete chip exists in RTL with its documented pads and works in simulation together with real 43205s. It has not been compared with an independent source, and no real iAPX 432 software has run on it: that needs a processor first.**

## Results

Command: `scripts/run_all.sh` (under two minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbenches |
| Pads | All 58 signal pads match the ports in name, width and direction, with BERLOUT/ as output only (J44) |
| Simulation, address map | About 17 million checks (varies with the seed), 0 failures |
| Simulation, registers | 750,434 checks, 0 failures |
| Simulation, arbiter | About 2.2 million checks, 0 failures |
| Simulation, processor bus | About 6.5 million checks, 0 failures with seeds 1 to 7 and 43204 |
| Joint test, without pads | About 2.1 million checks, 0 failures with seeds 1 to 8 |
| Joint test, with the pads of both chips | About 5.5 million checks, 0 failures with seeds 1 to 8 |
| Formal, prove and cover | Address map, registers and arbiter pass. **The other blocks have no proofs** |
| Synthesis, Yosys generic | Address map 831 cells, registers 604, arbiter 176, processor bus 4846, memory bus 2074, errors 1111, checker 117, core 8968, complete chip 8886. No latches, no signal with two drivers |

## The joint test

The scripts of the 43202 also run this test with that processor's own [bus blocks](../../intel_43202/report/final_report.md) in place of the models described here.

`tb_intel_43204_joint` has three processor modules with a master and a checker BIU on each of four buses, and four 43205 cores with their arrays. The processors are models that run random traffic. It covers:

- Private memory, checked byte by byte; counters shared under read-modify-write locks, also across two buses; interprocessor messages; registers of all nodes, by word and byte; timeouts.
- Transient faults on bus wires, module outputs, request lines and report lines, two errors in one window, and one dead or stuck copy of a report line. No access is lost, and all logs agree.
- The commands Test Detection, Test Report, Detach, Attach, Interchange and Clear PU.
- The permanent loss of a bus and of a processor module, and a married pair of which one half dies while work goes on.
- With pads: inputs are valid only for a tenth of a clock on each side of their edge and carry noise otherwise. Outputs must change exactly at their edge.

The two chips were written from the same manuals, so their agreement shows consistency, not correctness.

## Fault check

Faults are put into copies of the RTL, one at a time.

| Blocks | Faults | Detected | Not detected |
| --- | --- | --- | --- |
| Address map, registers | 53 | 53 | One of them only by the proof |
| Arbiter | 16 | 16 | - |
| Processor bus | 40 | 34 | 6, by neither the block test nor the joint test, see below |
| Memory bus, errors, checker, core, one in the 43205 | 44 | 36 (two hang the test) | 8, see below |

Processor bus, the six missed: a locked access to register space, the slot of a retry when both halves are done, retry of a read whose data is already moving, the stretch during recovery, readiness of a Force Bad ECC request, and the start of the MMAL/ and MMAH/ sequence at a retry. Some may make no difference by design; this has not been shown.

The other eight, with one seed:

- Two concern the ID of closely spaced messages. One of them is caught with another seed.
- A register request with a wrong bus ID, or with bad parity, is not refused. The first never occurs. After the second an error report follows, which drops the request anyway.
- A message accepted although an error report starts in that clock.
- The limit of three waiting grants, which three processor modules cannot exceed.
- A bus given up that goes on reporting on MERL.
- The Force Bad ECC mark of the 43205, which that chip's own test covers.

## Found while building

- **The arbiter used pins at the wrong edge.** It works on the falling edge of CLKA, but its inputs "your turn in the lock queue" and "stop" came directly from MACD, CTL and BERL, which are valid only at the rising edge. In simulation without pad noise everything passed; with noise the first queued lock hung. The arbiter now gets registered signals only.
- **Two processors could block each other for good,** each with a locked access over the same two buses and one lock in hand. A read now takes its place in the queue when it appears on the bus (J7).
- **Two messages that followed each other closely** overwrote the processor ID of the first, so it was lost.
- **After the death of one half of a married pair both halves could drive the pins.** The failed module now leaves the pair too, as US 4,503,535 FIG. 3 has it.
- **The 43205 shut down healthy memory** when a Force Bad ECC request was repeated after an error report, because it took its own mark for damage. Fixed there (K58).
- The first address map let only the answering BIU recognize an IPC access. Page 9-3 says that the BIUs on buses 0 and 2 both use the memory bus for it.
- Yosys turned a case statement into a ROM, whose contents are free in the induction step, so a true property failed. The proof scripts now use `proc -norom`.

## Open

- An independent oracle. The tests take field values from the transcribed tables, but the tables and the RTL come from the same manual.
- Formal proofs for the processor bus, memory bus and error blocks, as listed in the [formal plan](../plans/formal_plan.md).
- Not tested: systems with one or two buses in the joint test (the block tests cover the address map for them), two failures at once, and the endings of an error cycle in J39 and J40. In a trial with both copies of BERL dead on one bus, the reports still arrived over the other buses and that bus was given up. But a memory module on it hears nothing and stays there, and wrong data reached a processor. The duplicated line exists to prevent this case.
- J25: after INIT without redundancy, no BIU answers a processor ID read. No source confirms this.
- Married pairs are tested in one arrangement, and loss of a bus while a pair is married is not tested.
