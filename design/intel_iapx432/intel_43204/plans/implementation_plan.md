# Implementation Plan: intel_43204

**Status: planned. No RTL exists.** Stages are ordered so that each one uses only settled parts of the [specification](../spec/spec.md), and so that a single BIU talks to the real 43205 as early as possible (stage 4). J numbers refer to the specification's ledger. A stage is done when its checks run in `scripts/run_all.sh`.

| Stage | Module | Content | Depends on |
| --- | --- | --- | --- |
| 0 | Specification | Processor bus, pin timing, recovery details, new ledger entries (see below). No RTL | - |
| 1 | `intel_43204_access_map` | Memory range and interleave match, address reordering, split of an access over two buses, interconnect address decode | J10 |
| 1 | `intel_43204_regs` | Registers 00 to 0D and 1A, INIT loading, access rights, command decode, update ports for later stages | J5, J6 |
| 2 | `intel_43204_arbiter` | Time-ordered queue, sort by logical ID, own place in the grant queue, the two slots of a retry | J13, J17 |
| 3 | `intel_43204_acd` | Processor bus slave for one BIU: address cycles, cancel, overlapped access, stretch, error and IPC meaning of ICS | J18 to J20 |
| 4 | `intel_43204_bus` | Memory bus requests and replies, RMW queue, register requests from other processors, timeout | J7 to J9 |
| 4 | `intel_43204_core` | All finished blocks connected, without pads. **First test against `intel_43205_core`** | - |
| 5 | Changes to `acd` and `bus` | Accesses over two buses (MMAL/, MMAH/, ICS), interprocessor messages on buses 0 and 2 | J16, J21 |
| 6 | `intel_43204_errors` | Reports on BERL and MERL, log, waiting period, retry, permanent errors, bus switching, Force Bad ECC, bad access flag, commands 1C to 1F | J1 to J3, J12, J14 |
| 7 | `intel_43204_checker` | FRC, buffer check, Test Detection (1B) | J12 |
| 7 | Changes to `bus` and `arbiter` | Married pairs: alternating roles, logical ID, Clear PU (18) | J22 |
| 8 | `intel_43204` | Top level with the documented pads | J19 |
| 9 | Joint system test | Two processors, two buses, BIUs and MCUs with their pads, bus and module failures | All above |

## Stage 0: specification additions

These sources were found while planning and are not yet used by the specification.

| Topic | Source | What it settles |
| --- | --- | --- |
| Processor bus cycles | 171873-001 (43201/43202 data sheet) printed pp.11 to 14 and Figures 11 to 17; [US 4,315,308](https://patents.google.com/patent/US4315308A/en), which the BIU patents name for this bus | Access word, states, cancel, overlapped write, three meanings of ICS. The patent calls PRQ and ICS "ISA" and "ISB" |
| Pin timing | 210963-001 pp.23, 24, drawings | ACD and PRQ are sampled at CLKB rise. ACD, ICSOUT and CLRPUOUT change after CLKB fall. RQ/, CONT/, NREQ/ are sampled at CLKA fall, and NREQOUT and RQOUT change after it. The other signals are as on the 43205 |
| Recovery | [US 4,503,535](https://patents.google.com/patent/US4503535A/en), state diagrams of the logger and recovery machines (Figures 5 to 7) | A second description of chapter 8, to be compared with it state by state |
| Shadowing | [US 4,503,534](https://patents.google.com/patent/US4503534A/en) | Marrying, splitting and role changes, for comparison with 6-3 to 6-6. One difference: J22 |

Proposed ledger entries. The adopted readings are to be confirmed in this stage.

| ID | Question | Proposed reading |
| --- | --- | --- |
| J17 | In the arbitration sort, US 4,480,307 lets units with a **0** bit drop out. US 4,473,880 says several times, and shows in its worked example, that zeros win | US 4,473,880, as the specification already does |
| J18 | The processor bus can code 16 and 32 bytes. The data sheet marks both as not implemented, and a memory bus message holds 16 bytes at most | Accept 16. Answer 32 with a bus error |
| J19 | The timing drawings leave out the sampling edge of ICS and MMAL/ | ICS with the other processor bus inputs, MMAL/ like MMAH/ |
| J20 | What happens to an address that no BIU accepts. Nothing found so far | Open. It decides whether a processor can hang, so search again before stage 3 |
| J21 | Which byte counts each half of an odd access over two buses has at the shared cycle | From 210963-001 p.14, worked out for every offset and length |
| J22 | When a married pair swaps roles: after each bus request issued by the module (manual, 6-5), or after replies and notifications too (US 4,503,534) | Open. Both modules only have to agree, but the choice shows on the bus |

The access word becomes a table, `spec/biu_acd_access.tsv`, checked by `scripts/check_interconnect_tables.py`.

## Shared with the 43205

These stay in `../intel_43205/src`, with one copy, and the scripts here refer to them by path. Any change to them reruns the 43205 checks too.

| Module | Use here |
| --- | --- |
| `intel_43205_bus_monitor` | Message framing, order of replies, timeout, parity. It needs new outputs: a grant is waiting, a request or notification may start |
| `intel_43205_report_line` | As it is, once for BERL and once for MERL |
| `intel_43205_bus_switch` | Needs a SPARE input (J1). The MCU ties it to 0 |

`regs`, `errors` and `checker` are written anew. The register sets, report causes and pins differ, and the BIU repeats reports on MERL where the MCU only listens.

## Decisions

- The rules on clocks, INIT, undocumented timing and Yosys syntax are those of the [43205 plan](../../intel_43205/plans/implementation_plan.md#decisions).
- One BIU decides from its own registers whether an access is its own. It learns about its partner only over MMAL/, MMAH/ and ICS, as on the real board, never through an internal shortcut.
- A processor access is held complete inside the BIU until its reply is safe, so that stage 6 can retry it. This is designed in at stage 4 because it was the hardest change to add later in the 43205.
- Reports, retry and shadowing shape the state that stages 2 to 5 keep. Each of those blocks therefore gets its "drop everything" and "repeat" inputs from the start, even while they are tied off.
- `scripts/run_synth.sh` fails on signals with two drivers from the first stage.

## Risks

| Risk | Handling |
| --- | --- |
| No independent oracle. Tests and RTL would share one reading of the manual | The worked example in US 4,473,880 is checked cycle by cycle. The 43205 is a partner written earlier, but from the same sources, so agreement between the two is a consistency check and not proof |
| Most processor-side behaviour comes from a data sheet for the 1981 processors and a patent filed in 1978 | Record any difference from the interconnect manual in the ledger. Do not mix revisions silently |
| Accesses over two buses with retry have many cases (which half is done, read, write, RMW, which part failed) | List them all in a table before stage 5, and count each one in the test |
| Lock step of a shadow pair breaks if any state starts differently | Test two complete modules clock by clock from random power-up states |

BIU latency is not documented, so the model will not be cycle-exact on the processor side.
