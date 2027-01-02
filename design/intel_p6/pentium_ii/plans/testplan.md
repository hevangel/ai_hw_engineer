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

Run `scripts/run_core.sh`. The first 21 images run in Unicorn lockstep,
with a required final HLT address and a complete memory comparison after
cache snoops. Seeds 423–430 vary physical destinations and operand
alignment for all 44 register and memory operations. Each result is
stored separately so a later instruction cannot hide an earlier error.

The 14 protected-mode images install only the expected interrupt gate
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

### SL264 cartridge clocks

Use `scripts/run_reset.sh` to compare both enables on every core edge
against the simulation clock count. In the extra `+cpuid +timing` run,
retry the first line, hold its reissue for at least two bus ticks, then
defer it for 21 clocks. Probe the same address during deferral and
require a single clean hit. Count four accepted beats per completed
line and require both odd and even core edges. Check the same guest
result as in the unstressed run. The package FreeDOS run stalls data
acceptance every fifth core clock and checks stable data and beat index
until the transfer. Require outstanding reads and writes to drain.

Exercise cached single-line and split locked updates with an external
owner before grant and after release. Repeat with retry and deferral.
Check uncached split updates and immediate and deferred hard errors.
For UC, WC, WT and WP on either half of a mixed operand, require three
direct transfers. Repeat under dirty eviction with normal, retry,
deferred and late returns. Require simultaneous direct and writeback
stalls except on a late return, when the victim must drain first.

### Fast system calls

Use the reset ROM to check CPUID.1 bit 11 and switch to user mode
and back using the SYSENTER MSRs. The GDT ends before the user pair.
In `tb/test_protection.py --sl264`, place both selector pairs beyond
the table limit. Check RPL masking, CS and SS, ESP, IF, CF, preserved
EBX and privileged execution after entry. Exercise VM86 entry too.
For zero and RPL-only selectors check #GP(0) before any stack change.
Check #UD for LOCK. Verify the TSS fault stack and unchanged MSR after
denied CPL 3 access and verify #GP on user SYSEXIT.

Repeat both instructions after clearing PE and loading real-mode CS.
The #GP vector in the real-mode IVT checks the saved IP. With last
branch recording enabled, check the entry address and kernel target
before any taken branch in the handler.

### Register rename and issue

Run `scripts/run_core.sh`. Require simultaneous MMX issue on ports 0
and 1 for the fixed two-chain workload and three seeded alias streams.
Each stream mixes 256 register operations with dependent MOVD, an
integer add and reverse MOVQ. Check the registers transferred to GPRs
and every final memory byte against Unicorn. Force a branch to wait
for a cold load while a younger write and EMMS are on the wrong path.
Check the live tag and destination after recovery. A separate #MF case
requires an older pending error to suppress MOVD to EBX.

### MMX load and store queues

The reset ROM stores MOVQ, reads the same bytes with PADDB, then
stores and reloads across a line. In core lockstep, delay a store
address with a cold pointer read and check the younger alias. Resolve
a branch after a cold load and check that a wrong-path store and
memory-source PXOR leave memory and the MM destination unchanged.

Run `python tb/test_protection.py work/p2/lockstep --sl264` from
the Pro directory. Check the UC byte enables and transfer count
for split reads and writes, invalidation between halves, MOVD and
all three low unpacks. Require no device transfer on a missing or
write-protected upper page, or a pending #MF. Return from #PF twice
before a successful read and require the original destination in
both handlers and exactly one transfer per half after recovery.

Inject a one-clock NMI or a held INTR after the first direct grant
while a snoop blocks the next grant. Require one interrupt, a saved
EIP after MOVQ, both halves of the correct value and exact bus masks.
Repeat on a restarted instruction after #PF. Change both frames and
the lower page cache policy during fault repair, invalidate both TLB
entries and verify that only the new mapping serves the retry.
