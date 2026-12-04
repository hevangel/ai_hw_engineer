# Am9512 verification plan

## Independent functional vectors

`scripts/gen_vectors.py` implements the documented format and stack model in
Python and writes `work/vectors.txt`. `tb/tb_top.cpp` replays each vector
through the real bus and compares:

- the full 16-byte stack after the command,
- the status byte,
- END, ERR and SVREQ.

The default run uses seed 9512 with 12,000 random arithmetic vectors and 192
directed vectors. The directed vectors include both service-request variants
of all 16 commands. Coverage includes exponent alignment, cancellation, ties
in both directions, sticky bits through carry or subtraction, the finite
exponent boundaries and exponent-only zero encodings. The bench also checks
nine literal result words from AMD's guide, p. 4-30 Table 3.

## Interface and handshake checks

The C++ testbench checks chip select and PAUSE on every transaction. It
queues a data read, a data write and a command during division, checks the
result and lower stack words, and holds a write strobe past acknowledgement
to detect duplicate pushes. It polls status during execution, checks clearing
of old flags on command issue and confirms that status reads clear ERR and
END. It checks both phases of the END pulse with EACK tied low, sampled
EACK and SVACK, positive and negative service requests, and reset during
division with full stack readback and a fresh command.

## Formal transport proof

`formal/amd_am9512.sby` proves the transport contract with the FPU replaced by
`formal/model_fpu.sv` (free result/status and variable completion latency):

- reset clears state, stack, status, END, ERR and SVREQ,
- after a completed arithmetic command, the stack and status match the
  documented stack model and the abstract FPU result/status,
- status bits 0 and 4 are always zero,
- state is IDLE or WAIT, and busy matches the state,
- END is not asserted while busy,
- PAUSE stays low for a busy stack transfer or command write awaiting acceptance,
- the stack stays stable during execution and a busy status read can acknowledge,
- CHSD preserves the zero word and publishes its sign and zero flags.

The cover task reaches single-add and double-divide completion, the exception
flags, SVREQ, END, reset during execution, deferred stack reads, writes and
command writes, a busy status read and CHSD of a signed zero with a nonzero
fraction.

The arithmetic datapath and public pin sequences are checked by simulation.
The abstract FPU proof checks the transport logic across completion latencies.

## Commands

```sh
sh design/amd_am9512/scripts/run_formal.sh
sh design/amd_am9512/scripts/run_sim.sh
sh design/amd_am9512/scripts/run_synth.sh
sh design/amd_am9512/scripts/run_all.sh
```

The scripts are intended to run in the repository toolchain container, where
`verilator`, `yosys`, `sby`, `z3` and `python3` are installed.

## Limits

- Original execution-cycle counts and analog timing are not verified.
- The overflow/underflow result encoding is a reconstruction assumption.
- The formal proof abstracts the FPU; arithmetic correctness rests on the
  independent Python oracle and the vector regression.
- The random vectors are finite samples; they do not prove an error bound for
  every representable input.