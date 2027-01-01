# Verification plan

Exercise all 256 opcode bytes. For each supported operation compare the
complete output with inline assembly on an MMX host. Cross boundary values
and exercise random operands with a fixed seed. Include zero, lane widths,
overshifts with high count bits, saturation, mixed signs and multiplication
overflow. Require invalid and zero output for every other encoding.
Later exercise real MMX software and x87 transitions in CPU lockstep,
including wrong-path execution, faults and interrupted memory accesses.

The coverage runner also iterates all 65,536 byte pairs on eight
operations. Each lane uses a different fixed offset modulo 256, preserving
exhaustive coverage per lane. This measures input coverage for byte
arithmetic and comparison. It does not measure line or toggle coverage.

The execution bench crosses every second opcode byte with every ModR/M
value in the MMX candidate interface. It checks the memory descriptor,
write enables, destination, data, TOP and empty bits, including seven
nonzero combinations of EM, TS and pending MF on each legal form.
It compares all immediate counts against native register-count shifts.
A separate sequence uses host FXSAVE snapshots before and after each
operation with nonzero initial TOP. The host saves and restores its own
context. The target does not need FXSAVE support to run this experiment.

## Shared core

Run `scripts/run_core.sh`. The first 14 images run in Unicorn lockstep,
with a required final HLT address and a complete memory comparison after
cache snoops. Seeds 423–430 vary physical destinations and operand
alignment for all 44 register and memory operations. Each result is
stored separately so a later instruction cannot hide an earlier error.

The 12 protected-mode images install only the expected interrupt gate
and require a single success HLT at 5100h. Check saved EIP and, for
page faults, CR2, the error code and the first page's sentinel. The
low-unpack case must read exactly four bytes before a following MOVQ
faults. The restore case takes a deliberate UD2 after restoring MM3
so its handler can check the register, saved exponent and EMMS tag word.
These tests use Intel's architectural behavior directly where Unicorn's
exception and x87 environment behavior differs.

## Identity and cache capacity

- The reset ROM expects EDX=0633h before initialization. In protected
  mode it checks CPUID, branches on MMX support, executes packed byte
  addition and validates the result and all four leaf 2 registers.
  The secondary startup ROM checks EDX and BSP status after SIPI.
- The instruction-cache test fills all 512 lines before checking every
  16-byte half. A snoop of line 511 must preserve line 447, which would
  share the same set in a Pro. The final flush must remove every line.
- Run the memory-order test against a sequential memory for both
  two-way and four-way data caches with and without a competing agent.
  The default seeds are 1–3. Set SEEDS for longer runs.
- The SL264 protection suite dirties four different tags in set 127,
  issues WBINVD, overwrites all four words, then issues INVD. Reading
  back the four original words checks writeback and discard across the
  full set. Pro and SL264 guest identification use separate expectations.

Two negative reset controls change only the expected signature or
descriptors. They must reach the failure HLT after zero or one I/O
transfers respectively. The normal completion path needs four transfers.

The SL264 package FreeDOS fixture issues WBINVD after verifying the
second FreeCOM prompt and before the success HLT. Check that the package
actually writes data to the external agent. The core fixtures use the
original BIOS with no final flush. The package timing includes cleanup.
