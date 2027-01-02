# 2026-12-24: PDP-8 printer flag set at power-on; SIMH display logger did not compile

## What broke

1. The Am29xx PDP-8 set the teleprinter flag at power-on. MAINDEC-8E D0FC
   enables interrupts early and expects no request, so it took an interrupt
   after its first `ION` and halted at 0001.
2. `system/_shared/simh_display/ws_log.c`, the headless SIMH display used to
   compare the PDP-1 and PDP-7 displays, did not compile as committed.

## Root cause

1. Assumption A6 chose "flag set" so that `TSF / JMP .-1 / TLS` would work
   without a priming character. The ledger already said that SIMH clears the
   flag and that DEC software prints a priming character.
2. A line added to the header comment closed the comment early.

## Why verification did not catch it

- The report said D0FC "needs the interactive console" and left it out. It
  does not; it only prints as it loops.
- Two console tests relied on the set flag, so they agreed with the RTL.
- The display oracle was not rebuilt after the last edit to its source; the
  tests used a binary built earlier.

## Fix and re-verification

- The flag resets to 0. D0FC passes (3,263,531 instructions, 60,000 compared
  one by one with SIMH, memory equal) and runs in `run_all.sh`. The two
  console tests print a priming character first; all 47 ISA tests pass.
- The comment is fixed and both display oracles were rebuilt from the
  committed source; `test_spacewar.py` passes with the new build.

## Prevention

- An assumption that contradicts the oracle needs a primary source, not a
  convenience argument.
- Try a diagnostic before recording why it cannot run.
- Rebuild an oracle from its source after every edit to that source.
