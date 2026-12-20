# AMD Am29540 Programmable FFT Address Sequencer

**First documented: 1985 (*Bipolar Microprocessor Logic and Interface Data
Book*, pp. 7-69..7-96, Order # `03567C`; also Order # `03567D` in the 1986
*Array Processing and Digital Signal Processing Handbook*).** The exact
introduction date is not established from the sources on hand.

The Am29540 is a single-chip address generator for fast Fourier transforms of
2 to 65,536 points. It produces every data, alternate, coefficient, shading and
real-valued-input address that a microcoded FFT processor needs, together with
the `IT COMP`, `FFT COMP` and `EVEN/ODD (KNZ/KZ)` loop flags. AMD's handbook
pairs it with the Am29501, Am29516/17, Am29520/21 and Am29526..29 to build a
4K-point FFT system on one board, replacing address PROMs or 10–20 SSI/MSI
packages. It is the sequencing element of the Am29500 signal-processing family.

The supported transforms are Radix-2/Radix-4, DIT/DIF and in-place/non-in-place,
plus Bergland real-valued-input forward/inverse transforms. The same source
selects which addresses are generated.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run verification:

```sh
sh design/amd_am29xxx/members/am29540/scripts/run_all.sh
```

Verified inside `ai-hw-engineer:latest`:
- The FFT-equivalence guard passes: the oracle drives complete R2/R4 FFTs (in-place and non-in-place), Bergland RVI forward/inverse transforms and Hann shading against an exact DFT.
- `verilator --lint-only -Wall` passes.
- SBY `bmc`, `prove` and `cover` (`smtbmc z3`) all report PASS.
- Lockstep plus closed-loop RTL FFT simulation: `cases=21378 checks=106895 failures=0`.
- Yosys 0.71 synthesis: `4492` cells, `check -assert` clean.

## Roadmap ownership

Chip member: [ai_hw_engineer#241](https://github.com/hevangel/ai_hw_engineer/issues/241);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
