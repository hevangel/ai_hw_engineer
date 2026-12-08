# IBM System/360 Model 20 (2020) System Specification

- **Target Machine**: IBM System/360 Model 20 (2020)
- **First Introduced**: 1966 (announced November 1964, first customer shipments 1966)
- **Tracking Issue**: `#390` (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 20 Functional Characteristics (A26-5847)

## Hardware Scope

Unlike Models 22 through 195, the Model 20 uses a distinct 16-bit architectural subset:
- **CPU**: `design/ibm_system360/src/ibm_s360_m20_cpu.sv` — eight 16-bit general-purpose registers (`R8..R15`; `R1..R7` raise a program check), 16-bit addressing, 32-bit PSW, `BAS`/`BASR`, 16-bit halfword arithmetic, SI/SS character instructions, `SVC`, and integrated byte I/O.
- **Core Storage**: 16 KiB byte-addressed core storage (4K/8K/12K/16K/32K historical options).
- **Integrated I/O**: IBM 2560 Multi-Function Card Machine (MFCM, `0x0C`) and IBM 2203 Line Printer (`0x0E`).
- **Operator Panel**: 2020 `SYSTEM RESET`, `START`, `STOP`, byte `ADDRESS`/`DATA` display and store, and `SYSTEM`/`MANUAL`/`WAIT`/`CHECK` lamps.
