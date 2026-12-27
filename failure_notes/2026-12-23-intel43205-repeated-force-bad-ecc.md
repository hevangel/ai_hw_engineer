# 43205: a repeated Force Bad ECC request shut down healthy memory

- **Design:** `design/intel_iapx432/intel_43205`
- **Found by:** the joint test of the 43204, `tb_intel_43204_joint`, the first time a real BIU sent requests to this chip

## What broke

With Force Bad ECC a BIU marks a memory word as damaged, by check bits that give syndrome 7F. If an error report stops the bus before the acknowledgment, the BIU repeats the request, as it repeats every unfinished access (172487-001 p.8-4). The first try may already have written the mark. The MCU checks a word before it writes, found its own mark, reported an uncorrectable error, and after the second report took the memory module out of service.

## Root cause

The storage controller treated every uncorrectable word alike. The manual does not mention a repeated Force Bad ECC, and no ledger entry said so.

The 43205's own tests repeated accesses after errors, but the modelled BIU never repeated this one. The proofs do not state what a repeated request should do. The gap was in the list of cases, which came from the same reading of the manual as the RTL.

## Fix

A Force Bad ECC request that finds syndrome 7F writes the mark again and reports nothing. Any other uncorrectable error is still reported. Ledger entry K58 records this as an assumption; no source confirms it.

Rerun: `scripts/run_all.sh` of the 43205 (lint, simulation, all proofs, synthesis) and of the 43204, with the joint test at core and pad level.

## Prevention

- The 43205 storage test now repeats Force Bad ECC, and fails if that never happens. The bus test checks the repeated request too.
- The joint test with the real 43204 is part of that chip's `scripts/run_all.sh`. A change to the 43205 must run it as well.
- For a protocol with retry, the test plan should list each request type with "repeated after it was carried out", not only the common ones.
