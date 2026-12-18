# scelbi_8h implementation plan

Issue: https://github.com/hevangel/ai_hw_engineer/issues/450

1. Research the 8H/8B split against primary SCELBI documents (Description,
   price guide, 8H Users/Assembly manuals, 8B Assembly #1106/#1109 pages,
   MEA manual) and corroborate with SIMH's SCELBI notes and Willegal's
   registry/SCELBAL pages. Record the difference table, software
   compatibility matrix and assumption ledger in `spec/spec.md`.
2. Parameterise the shared board (`system/scelbi_8b/src/scelbi_8b.sv`)
   with `MEM_BYTES` (default 16384 = 8B; 4096 = 8H), guard CPU/host
   accesses to the fitted range (A1), and export `memory_bytes` for the
   host panel. No duplicated RTL.
3. Transcribe the 8H Users Manual sample programs (memory diagnostic,
   light flasher) into `scripts/prepare_8h_image.py` with the documented
   reset-trampoline relocations (A2) that replace the operator's
   front-panel entry.
4. RTL tests: diagnostic pass on pages 01 and 017 octal, diagnostic
   fail-halt on page 020 octal, flasher page cycling, memory-boundary
   loader. Run the full 8B suite afterwards (shared-RTL regression gate).
5. Host: reuse the shared simulator/server plumbing; 8H web folder with
   RAM-fitted readout from RTL state and LOAD DIAGNOSTIC / LOAD FLASHER
   POKE loaders. Backend test drives the diagnostic to its halt over HTTP.
6. Report exact commands/results/limitations in `report/final_report.md`,
   including the Tiny SCELBAL non-verification evidence.
