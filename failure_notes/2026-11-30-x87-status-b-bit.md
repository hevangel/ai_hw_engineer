# 2026-11-30 — 80387: status word B bit did not mirror ES

**Design:** `design/intel_8087` (shared x87 controller), built as the 80387 (`VARIANT = 2`).
**Found by:** the 80386 lockstep trace bench running `MFTEST.COM`. The run used the native 386–387 protocol with ERROR# wired to the 386, against Bochs at CPU level 4 with CR0.NE = 1 (`design/intel_80386/intel_80386dx`, scenario `mf`).

## What broke

The #MF handler's FNSTSW m16 stored status B0xxh in Bochs but 30xxh in the RTL. FSTENV images showed the same difference.

On the 80387, bit 15 (B) is a copy of ES, the error summary, kept for 8087 compatibility. The controller did two things instead:
- **Stored images** (FSTSW, FSTENV, FSAVE, FSTSW AX): B was always 0.
- **Status output:** B showed the controller's busy flag, which is the 8087 meaning.

## Why verification missed it

- **80387 host differential bench:** ES is never set when a status word is stored, because its cases run with exceptions masked or check the status before any store. With ES = 0, B = 0 in both models.
- **Earlier lockstep software** (FPUTEST, Lua): neither unmasks an exception.
- **Earlier 386 port:** it was synchronous and waited for the 387 to finish, so the status was never observed while busy.

The first stimulus to store a status word with ES = 1 was the #MF test.

## Fix and re-verification

- **Fix:** for VARIANT 2, bit 15 of the status image is ES, and `status_o` reports that image. The 8087 and 80287 keep their earlier behaviour: image B = 0, `status_o` B = busy.
- **MFTEST:** 0 mismatches on the core, DX and SX models (3 × #MF, all four image formats unaffected).
- **Regressions:** the 8087, 80287 and 80387 host-differential regressions rerun in the gate (results in `design/intel_80386/intel_80386dx/report/final_report.md`).

## Prevention

- Status-word tests must include stores taken with ES = 1, i.e. with an unmasked exception pending. MFTEST now does this in the 386 software gate.
- For each status bit, the 80387 spec now says what it reflects (N24 in `design/intel_80387/intel_80387dx/spec`).
