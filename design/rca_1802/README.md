# RCA CDP1802 ("COSMAC") Microprocessor

The **RCA CDP1802** ("COSMAC") is an 8-bit static CMOS microprocessor introduced in 1976. Its register-oriented architecture (16 × 16-bit scratchpad registers `R[0..15]`, selectable program counter `P` and data pointer `X`), on-chip DMA (`R[0]`), front-panel `LOAD` mode, `Q` output flip-flop, and four external flags (`EF1..EF4`) powered the COSMAC Elf, Netronics ELF II, Quest Super Elf, RCA COSMAC VIP, RCA Studio II, COMX-35, and numerous spacecraft instruments.

- **First-introduced year:** 1976 (RCA *MPM-201 User Manual for the CDP1802 COSMAC Microprocessor*, 1976).
- **Tracking issue:** `hevangel/ai_engineer#472`.
- **Canonical path:** `design/rca_1802/`.

## Verification

Run the full verification suite inside Docker from the repository root:

```sh
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" \
  hevangel/ai-hw-engineer:latest sh design/rca_1802/scripts/run_all.sh
```

## Documents

- Specification & assumption ledger: [spec/spec.md](spec/spec.md)
- Implementation plan: [plans/implementation_plan.md](plans/implementation_plan.md)
- RTL: [src/rca_1802.sv](src/rca_1802.sv)
- Formal: [formal/rca_1802.sby](formal/rca_1802.sby), [formal/rca_1802_props.sv](formal/rca_1802_props.sv)
- Testbench: [tb/tb_rca_1802.cpp](tb/tb_rca_1802.cpp)
- Final report: [report/final_report.md](report/final_report.md)
