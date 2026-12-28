# 2026-12-27: saturn_486 firmware flushed an uninitialised L2 in write-back mode

## What broke

`system/saturn_486/fw/setup.s` cleared the second level cache with write-back
selected (82424TX register 52h = 02h) before enabling it. At power-on the tag,
data and dirty SRAMs hold anything, so the flush wrote random lines into DRAM.

It was observed when the same sequence ran in front of a third-party BIOS
(`fw/stub.s` before the Bochs BIOS): the VGA BIOS, shadowed into DRAM, never
started. Reading its copy with the caches on showed 20 dwords, in whole
16-byte lines, that differed from the copy made before.

## Root cause

The 82424TX specification already says to flush with write-through selected,
which only invalidates. The firmware did not follow it, and its comment said
the opposite. The chip behaves as specified.

The set-up checks passed because each memory test wrote its own data after
the flush, so nothing written before it was ever read again. The run's only
evidence of harm was in memory no check looked at.

## Fix

`fw/chip.inc` writes 52h = 00h before WBINVD; the set-up firmware and the boot
stub both use it.

## Prevention

`fw/setup.s` now fills 320 KB before the caches come on and compares it after
(code 41). With the old value the run ends in "SETUP FAIL 41". AGENTS.md now
asks for this kind of check in bring-up code.
