# 2026-12-14 - PDP-1: check-status showed "break on" for a request

## What broke

`system/pdp1_am29xx/src/pdp1_io.sv` built check-status (CKS) bit 6 (`004000`,
"sequence break on") from `sbs_on_o`. In one-channel mode that signal is
enable OR request OR break in progress. Any device completion requests a
break even when the break system is off, so after a punch, typewriter
output, printer or drum completion CKS reported the system on. SIMH reports
`sbs & SB_ON`, the enable alone.

The bit came in with commit 8b030d52 ("check-status word at SIMH's
positions"). That commit placed the bits where SIMH has them but took the
signal that already existed. Its tests read CKS only for the drum busy bit.

## How it was found

The new `test_cks.py` (punch, print, space with completion waits, CKS read
after each) differed from SIMH after the first punch: RTL `124000`, SIMH
`120000`.

## Fix

CKS bit 6 is now `sbs_enb_q`. `sbs_on_o` keeps its wider meaning for the
`JMP I` dismiss logic, which needs it. All sequence-break tests (`test_sbs`,
`test_sbs16`, `test_drumsbs`) and the other device tests still pass against
SIMH.

## Prevention

When a status word is "moved to the oracle's bit positions", each bit's
source signal needs the oracle's definition too, and a test must read the
word after each event that can change that bit. The new test reads CKS after
each completion, not only the bit under development.
