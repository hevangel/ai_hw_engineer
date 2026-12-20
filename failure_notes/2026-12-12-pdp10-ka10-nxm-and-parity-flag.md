# PDP-10 KA10: non-existent memory, fetch abort and PI parity flag missing — 2026-12-12

## What broke and how it was found

`system/pdp10_am29xx` had been reported complete (directed tests and 200
random programs identical to SIMH's KA10). Running DEC's own KA10 processor
diagnostics (MAINDEC-10-DAKAA..DAKDB from the KLAD pack, January 1977)
for the first time exposed three defects, all in DAKAH (basic instruction
diagnostic 8):

- **MOD53** halted at 031575: `CAM -1` must set the APR non-existent-memory
  flag. The RTL always had 256K words and never set the NXM flag.
- **MOD60** halted at 032027: `CONO PI,40000` must set, and `CONO PI,100000`
  clear, the CPA parity-interrupt enable read back by CONI PI bit 20. The
  RTL did not have the flag.
- **MOD180** looped at 035630: with the protection limit at zero, an
  instruction fetch in user mode must set the protection flag and take the
  APR interrupt. Once aborts existed, the first version sent a failed fetch
  straight to LAST, which refetched forever without checking interrupts.

Running the same image on SIMH (`set cpu 128K`) confirmed the expected
behaviour: SIMH completes DAKAH's iterations. Given the RTL's 256K memory,
SIMH stops at MOD53 too.

## Root cause and why verification missed it

The spec stated "256K words of core, SIMH's default size", which made a
non-existent reference impossible, so the NXM path was never built. Every
check shared that configuration: the oracle ran SIMH at 256K, the
directed tests never referenced missing memory, and the random generator
keeps addresses inside its own blocks. The protection path existed only
for writes (the write was suppressed); SIMH abandons the instruction on any
failed reference, read or write, but no user-mode test read outside its
limits or fetched outside them.

The parity-enable flag is architecturally a no-op without parity errors,
and the SIMH comparison of CONI PI could not see it because no test wrote
those CONO bits.

The shared misreading was "SIMH at its default configuration is the whole
contract". The real KA10 shipped with 16K-256K of core, and DEC's
diagnostics test the boundary.

## Fix and re-verification

- `mem_size_i` (16K-256K, `--memk` on the simulator and on
  `scripts/oracle.py`, which passes `set cpu NK` to SIMH).
- A failed reference (protection, or physical address at or above the
  memory size) replaces the referencing microword with a no-op that jumps
  to LAST, or for an instruction fetch to the new FABORT routine, which
  takes a pending interrupt first; the APR protection or NXM flag is set.
  This follows SIMH's `Mem_read_ka`/`Mem_write_ka` returning 1 and the
  fetch path's `goto st_pi` (spec assumption A9).
- PI parity-enable flag (A10).
- `scripts/run_all.sh` passes: lint, build, all directed tests, 200 × 400
  random programs, synthesis. `scripts/run_diags.sh`: all 21 diagnostics
  pass (DAKAA-DAKAG also identical to SIMH instruction by instruction;
  DAKBD stops in memory sizing exactly as SIMH does).

## Prevention

- `scripts/run_diags.sh` runs DEC's 21 KA10 diagnostics in
  `scripts/run_all.sh`, as AGENTS.md requires real historical software in
  every processor regression. The system had shipped without it because no
  loader or tape device existed; diagnostics are now loaded from their
  assembled listings (`scripts/lst10img.py`).
- Lesson, recorded in the PDP-10 test plan: when the reference emulator's
  default sets a resource to its architectural maximum (memory, devices),
  test at least one smaller configuration, so that boundary behaviour
  (non-existent memory, missing devices) is exercised. DAKAH and DAKBD run
  at 128K words.
- A mutation check is recorded in the report: a planted JFFO fault is
  reported by DAKAM with DEC's fault number, so the diagnostics are known
  to see microcode faults that the random sweep would also need to hit.
