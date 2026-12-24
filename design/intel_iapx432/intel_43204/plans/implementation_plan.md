# Implementation Plan: intel_43204

**Status: all stages done.** Results and gaps are in the [report](../report/final_report.md). Stages 4 to 7 and 9 were tested with one joint test instead of one test per stage. Stages are ordered so that each one uses only settled parts of the [specification](../spec/spec.md), and so that a single BIU talks to the real 43205 as early as possible (stage 4). J numbers refer to the specification's ledger. A stage is done when its checks run in `scripts/run_all.sh`.

| Stage | Module | Content | Depends on |
| --- | --- | --- | --- |
| 0 | Specification | Processor bus, pin timing, recovery details, new ledger entries (see below). No RTL | - |
| 1 | `intel_43204_access_map` | Memory range and interleave match, address reordering, split of an access over two buses, interconnect address decode | J10 |
| 1 | `intel_43204_regs` | Registers 00 to 0D and 1A, INIT loading, access rights, command decode, update ports for later stages | J5, J6 |
| 2 | `intel_43204_arbiter` | Time-ordered queue, sort by logical ID, own place in the grant queue, the two slots of a retry | J13, J17 |
| 3 | `intel_43204_acd` | Processor bus slave for one BIU: address cycles, cancel, overlapped access, stretch, error and IPC meaning of ICS | J18, J20, J23 |
| 4 | `intel_43204_bus` | Memory bus requests and replies, RMW queue, register requests from other processors, timeout | J7 to J9 |
| 4 | `intel_43204_core` | All finished blocks connected, without pads. **First test against `intel_43205_core`** | - |
| 5 | Changes to `acd` and `bus` | Accesses over two buses (MMAL/, MMAH/, ICS), interprocessor messages on buses 0 and 2 | J16, J21 |
| 6 | `intel_43204_errors` | Reports on BERL and MERL, log, waiting period, retry, permanent errors, bus switching, Force Bad ECC, bad access flag, commands 1C to 1F | J1 to J3, J12, J14, J24 |
| 7 | `intel_43204_checker` | FRC, buffer check, Test Detection (1B) | J12 |
| 7 | Changes to `bus` and `arbiter` | Married pairs: alternating roles, logical ID, Clear PU (18) | J22 |
| 8 | `intel_43204` | Top level with the documented pads | J19 |
| 9 | Joint system test | Three processor modules, four buses, BIUs and MCUs with their pads, bus and module failures | All above |

## Stage 0: specification additions

**Done.** No RTL was written.

| Topic | Where | Result |
| --- | --- | --- |
| Processor bus cycles | [Spec 11.1](../spec/spec.md), `biu_acd_states.tsv`, `biu_acd_access.tsv` | States, access word, three meanings of ICS, checked against six timing drawings |
| Pin timing | Spec 11.2 | Every signal pad has an edge. Four edges are not drawn (J19) |
| Two-bus accesses | Spec 2.3 | Which BIU serves which transfer, checked for every offset and length (J21) |
| Recovery | Spec 6.4, 7 | US 4,503,535 agrees with the manual. It adds one rule (J24) and one detail: a BIU's memory bus keeps running between a report on MERL and the one on BERL |
| Shadowing | Spec 8.2 | US 4,503,534 agrees, with one reading to choose (J22) |

Ledger entries J17 to J24 are in the specification. The main question is answered: **an address that no BIU accepts gives a bus error**, because nobody pulls ICS low (J20).

The 43205 was changed to follow J24.

## Stage 1: address map and registers

**Done.** Results are in the [report](../report/final_report.md). Both blocks are used unchanged by the later stages:

- The address map tells a BIU which part of an access is its own, the bus address and byte count of that part, and how many transfers it waits. It also says whether the BIU answers the processor: for the IPC register both bus 0 and bus 2 take part, but one stays quiet.
- Two cases are left to stage 5: an access with only one owned half (J28), and the message that keeps both IPC registers equal.
- The register block has an update port for each event of the later stages.

Ledger entries J25 to J32 are new. J25 matters most: after INIT without redundancy no BIU answers a read of the processor ID.

## Shared with the 43205

These stay in `../intel_43205/src`, with one copy, and the scripts here refer to them by path. Any change to them reruns the 43205 checks too.

| Module | Use here |
| --- | --- |
| `intel_43205_bus_monitor` | Message framing, order of replies, timeout, parity. It got new outputs: a grant is waiting, a request or notification may start |
| `intel_43205_report_line` | As it is, once for BERL and once for MERL |
| `intel_43205_bus_switch` | Got a SPARE input (J1). The MCU ties it to 0 |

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
