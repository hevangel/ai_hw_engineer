# 2026-12-12 — Intel 80286 ARPL raised #GP(0) on null-index source selector (`src[15:2] == 0`)

## 1. What broke and how it was observed

Booting unchanged IBM Operating System/2 Version 1.10 (`IBMOS211-VGA.json`, build `88300`, VGA Presentation Manager) on the IBM PC AT 5170 (`system/ibm_pc_at_5170` with 4 MB RAM and Type 2 fixed disk) reached protected-mode kernel initialization and halted with:

```text
The system detected a general protection
fault (trap D) in a system call.
CS=3393 IP=390E SS=0067 SP=07E8 ERRCD=0000
TRAP 000D
AX=0000 BX=0000 CX=0000 DX=0001 BP=06A0
SI=00C8 DI=46C8 DS=09C0 ES=0000 FLG=3202
CS=00B0 IP=9415 SS=0038 SP=0AD0 MSW=FFF3
The system detected an internal processing
error at location # 00B0:0771.
The system is stopped.
```

Inspecting the captured RTL trace (`os2_11_debug/trace.txt`) and `OS2KRNL` disassembly around the syscall path revealed that `00B0:7748` (kernel syscall dispatcher) executed:

```text
00B0:776E  mov  ax, ss:[si+046Ch]   ; caller CS selector (ring 2 / 3)
00B0:7773  mov  di, 0002h           ; constant min RPL = 2 in bits [1:0]
00B0:7776  arpl ax, di              ; adjust caller CS RPL to >= 2
```

Because `DI = 0x0002` has `DI[15:2] == 0`, the RTL raised `#GP(0)` directly from `00B0:7776` instead of adjusting `AX[1:0]`. That fault entered `TRAP 000D`, which invoked `SYSINIT` error exit (`00B0:050D` -> `3393:390E` -> `UnlinkPTDA`), where `DS=09C0` led into a follow-on `00B0:9415` GPF and kernel panic.

## 2. Root cause

`design/intel_80286/src/intel_80286.sv` contained an explicit early-stepping check:

```systemverilog
end else if (arpl_op && arpl_source[15:2]==0) begin
    enter_event(13,instruction_ip,1'b0,1'b1,1'b1,16'd0); state<=EVENT_START;
```

This modeled a documented early B-2/B-3 stepping erratum from the *Intel 80286(B-2/B-3) Information Sheet* (1984-11-21) where `ARPL` faulted if bits `[15:2]` of the source operand were zero. Production C/E-step 80286 silicon and *Intel 210498-005 Appendix B* (`ARPL`, p. B-10) execute `ARPL` purely as a low-2-bit RPL comparison without faulting on `src[15:2] == 0`, and IBM OS/2 1.10 directly relies on `MOV DI, 2; ARPL AX, DI` in `OS2KRNL`.

Why verification missed it:
- `design/intel_80286/tb/bootstrap.cpp` (`protected_arpl_contracts`) explicitly tested and asserted that `ARPL [DS:0000], CX` with `CX = 0x0003` faulted with `#GP(0)`.
- `design/intel_80286/tb/pce_oracle/waivers.json` explicitly waived all 48 `selector_query.arpl.*.src000[0-3].cpl*` oracle mismatches where PCE-286 (and 86Box `opARPL`) executed cleanly instead of faulting.

## 3. Fix and re-verification

- Removed the `arpl_op && arpl_source[15:2]==0` `#GP(0)` check from `design/intel_80286/src/intel_80286.sv`, citing Intel 210498-005 Appendix B (`ARPL`, p. B-10).
- Removed the `selector_query.arpl.*.src000[0-3].cpl*` waiver from `design/intel_80286/tb/pce_oracle/waivers.json`.
- Replaced the null-source `#GP(0)` test in `design/intel_80286/tb/bootstrap.cpp` (`protected_arpl_contracts`) with positive contract tests covering both memory-operand `ARPL [DS:0000], CX` (`CX=0x0003`) and `MOV DI, 2; ARPL AX, DI`.
- Updated `design/intel_80286/spec/protected_execution.md` and `design/intel_80286/plans/isa_inventory.md`.
- Re-verified with `verilator --lint-only -Wall`, `Vintel_80286 --arpl`, `design/intel_80286/scripts/run_pce_oracle.sh`, and live boot of IBM OS/2 1.10 Presentation Manager on `system/ibm_pc_at_5170`.

## 4. Prevention plan

- Do not waive emulator disagreements on core ISA instructions (`waivers.json`) in favor of early-stepping silicon errata sheets without checking Intel 210498-005 Appendix B and OS/2 / production AT software expectations.
- Treat constant-RPL `ARPL reg, 2` / `ARPL mem, 3` (`src[15:2] == 0`) as normal production 80286 execution in the `intel_80286` regression and PCE oracle suite.
