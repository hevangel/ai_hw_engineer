# Am9512 formal plan

## Goal

Prove the stack, status, command-completion and bus-transport behavior of the
Am9512 independent of the arithmetic datapath. The FPU is replaced by an
abstract model with free result/status and completion latency, so the
proof can focus on the documented stack movement and the command state machine.

## Model

`formal/model_fpu.sv` implements the `amd_am9512_fpu` interface with:

- free `result_o` and `status_o`,
- a `start -> done` handshake with a solver-selected wait,
- `busy_o` high between start and done.

`formal/documented_stack.svh` independently encodes the 1980 chapter's stack
tables and status rules for each command. It is written from the source, not
from the RTL.

## Properties

- Reset: state IDLE, stack zero, status zero, cycle-done/end/service/err clear.
- Command completion: state returns to IDLE, END is high, the
  stack equals the documented stack for the latched opcode, and the status
  equals the documented status.
- Status bits 0 and 4 are always zero.
- State is IDLE or WAIT; WAIT implies busy.
- END is not asserted while busy.
- An unacknowledged stack transfer or command write remains on PAUSE while busy.
- The stack is stable until the arithmetic result commits. A status read can
  acknowledge during execution and clears ERR.
- CHSD preserves a zero operand and reports the sign and zero flags.
- Data bus output enable follows CS/RD.

## Cover

- reach WAIT,
- single-precision add completion,
- double-precision divide completion,
- divide, underflow and overflow status bits,
- SVREQ,
- END,
- reset during a command,
- busy data read, data write and command write waiting on PAUSE,
- busy status read,
- CHSD of a negative zero encoding with a nonzero fraction.

## Tasks and known limits

`amd_am9512.sby` runs `bmc`, `prove` and `cover` with z3 and ABC PDR. The
proof covers transport. Independent vectors check stack rotation and the
arithmetic datapath. The proof model abstracts the original microcycle counts
and electrical timing.

Run:

```sh
sh design/amd_am9512/scripts/run_formal.sh
```