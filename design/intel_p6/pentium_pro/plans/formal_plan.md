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
| [Alias table](../formal/p6_rat.svh) | The accepted prefix fits the input, ROB and memory buffers. All operands are available for renaming. A preceding full write supplies the next dependent operand's tag. Recovery and stalls block allocation. |
| [Reservation station](../formal/p6_rs.svh) | Simultaneously allocated slots are free, distinct and in range. No entry issues twice, while unready or during clear. |
| [Reorder buffer](../formal/p6_rob.svh) | Retirement is a prefix of occupied slots. Faults and replays exclude retirement. With a valid head, retired slots are complete and fault-free, taken branches retire first, and guarded updates wait for successful target checks. |

The sequential reference in `tb/tb_ooo.sv` checks value forwarding and
recovery over many cycles. Use `tb/test_protection.py` for architectural
checks that span the engine and the system sequencer.
