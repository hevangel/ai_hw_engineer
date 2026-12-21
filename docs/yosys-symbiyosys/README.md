# Yosys + SymbiYosys Documentation

The root image pins [Yosys 0.72](https://github.com/YosysHQ/yosys/releases/tag/v0.72).
That release adds `prep -formal` for formal elaboration. The existing
`read -formal` and `prep` flows are exercised by the repository's SBY and
EQY probes.

This folder covers both Yosys (open-source synthesis framework) and SymbiYosys (formal verification front-end).

## Documentation Files

### Yosys
- [Yosys Overview](yosys-overview.md) - What Yosys is and synthesis flow
- [Yosys Installation](yosys-installation.md) - Building and installing Yosys
- [Yosys Synthesis](yosys-synthesis.md) - Running synthesis flows
- [Yosys Command Reference](yosys-commands.md) - Key Yosys commands

### SymbiYosys
- [SymbiYosys Overview](sby-overview.md) - Formal verification with SymbiYosys
- [SBY File Format](sby-reference.md) - .sby configuration file reference
- [SVA Properties](sva-properties.md) - SystemVerilog assertions for formal
- [Formal Verification Guide](formal-guide.md) - Practical formal verification

## Key Links

- Yosys: https://github.com/YosysHQ/yosys
- Yosys Docs: https://yosyshq.readthedocs.io/projects/yosys/en/latest/
- SymbiYosys: https://github.com/YosysHQ/sby
- SBY Docs: https://yosyshq.readthedocs.io/projects/sby/en/latest/
- License: ISC License (Yosys), ISC License (SymbiYosys)

## Qualified baseline

Yosys, SymbiYosys (`smtbmc z3`, `smtbmc yices`, `abc pdr`) and their failure diagnostics are qualified; Boolector and AIGER engines and the slang plugin are not installed.

Pins, license, compatibility with the other pinned tools, and supported/unsupported behavior are recorded in [EDA tool baseline](../eda-tool-baseline.md) and the probe results in [EDA tool qualification](../eda-tool-qualification.md).
