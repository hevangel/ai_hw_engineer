# Intel 8085 Implementation Plan

1. **Core RTL (`src/intel_8085_alu.sv`, `src/intel_8085.sv`):**
   - Self-contained 8-bit ALU matching 8080/8085 Programming Manual flags.
   - Core FSM extending the clean 8080 transaction architecture with `RIM` (`20h`), `SIM` (`30h`), `SID`/`SOD`, `TRAP` (NMI, edge+level, `0024h`), `RST 7.5` (edge-latched, `003Ch`), `RST 6.5` (level, `0034h`), `RST 5.5` (level, `002Ch`), and `INTR`.
2. **Native Multiplexed Bus Wrapper (`src/intel_8085_chip.sv`):**
   - Single-clock synchronous `x1_i` with `CLK OUT = X1 / 2` divider and `clk_en`.
   - `T1` (`ALE=1`, `AD=A7:0`), `T2` (`RD#`/`WR#`/`INTA#`), `TW` (`READY=0` wait states), `T3` (latch/complete).
   - `HOLD`/`HLDA` bus tri-state via explicit `*_oe_o` enables.
3. **Verification:**
   - Formal (`formal/intel_8085.sby`, `formal/intel_8085_chip.sby`) — BMC, prove, and cover.
   - Real historical software (`TST8080.COM`, `8080PRE.COM`, `CPUTEST.COM`) pinned by SHA-256 against `superzazu/i8080` oracle.
   - Directed C++/Verilator 8085-feature & native multiplexed bus suite (`tb/tb_8085_native.cpp`).
   - Xezim UVM (`tb/intel_8085_if.sv`, `tb/intel_8085_uvm_pkg.sv`, `tb/tb_top.sv`).
   - Verilator `--lint-only -Wall` and Yosys generic synthesis (`0 $dlatch`).
4. **Documentation:** `README.md`, `report/final_report.md`, update `design/README.md`.
