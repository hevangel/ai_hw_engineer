# 2026-12-07 — IBM System/360 and Model 30 defects found by external review

## What broke and how it was observed

An external code and specification review of `design/ibm_system360/` and
`system/ibm_s360_model30/` (at commit `64ee3874`) against *IBM System/360
Principles of Operation* (A22-6821-7), *Model 30 Functional Characteristics*
(GA24-3231-7), and the 2821/2841/2400 component manuals identified **48
findings** (21 HIGH, 23 MEDIUM, 4 LOW) across five areas despite clean
Verilator lint and passing self-written testbenches:

1. **CPU core (`ibm_s360_cpu.sv`)**:
   - Storage protection exempted storage key 0 instead of PSW key 0 (A22-6821-7
     pp. 17, 70), allowing problem programs to write into key-0 supervisor
     storage and blocking key-0 supervisor writes into nonzero-key storage.
   - `SPM` read condition code and program mask from Verilog bits `[2]`, `[3]`,
     `[4:7]` instead of S/360 bits 2–7 (`[29:28]`, `[27:24]`, p. 73).
   - `SLA` and `SLDA` zero-extended before comparing shifted-out bits against
     the sign, falsely reporting overflow on every negative operand (p. 33).
   - Program interruptions were overwritten and dropped in `S_CHECK` when an
     external or I/O interruption was pending at the same instruction boundary
     (p. 83).
   - `EXECUTE` of a faulting or `SVC` subject stored the subject's ILC and
     address instead of `EX`'s ILC (2) and `EX_IA + 4` (p. 67).
   - `M`/`D` did not check even R1 (p. 31); fullword operands did not check
     word alignment (p. 19); `DIAGNOSE` (`0x83`) was not marked privileged
     (p. 76).
2. **Decimal, Editing, and SS logical (`ibm_s360_cpu.sv`)**:
   - `MP` omitted subtracting 10 on carries `>= 10` (`0000099C * 099C` yielded
     `00092A1C` instead of `0009801C`) and missed the last leading-zero digit
     check.
   - `CP` inverted CC 1/2 when comparing two negative numbers (`-5` vs `-3`
     gave CC 2).
   - `AP`/`SP` on 1-byte operands failed to fold the rightmost byte into the
     zero detector (`0C + 1C` gave `1C`, CC 0).
   - `NC`/`OC`/`XC` left the condition code unchanged instead of setting CC 0
     (zero) or CC 1 (nonzero) (p. 56).
   - `ED`/`EDMK` failed to clear the significance indicator on a field
     separator (`0x22`), eagerly checked the source address even with no digit
     selectors, and terminated instead of raising Data Exception (code 7) on a
     high-nibble sign code (pp. 57–61).
   - `TR`/`TRT` eagerly checked all 256 table bytes instead of only referenced
     bytes (p. 51).
3. **Floating-point (`ibm_s360_fpu.sv`)**:
   - `HDR`/`HER` skipped the guard digit, normalization, true-zero check, and
     exponent-underflow check (p. 48).
   - `CER`/`CE`/`CDR`/`CD` did not use the guard-digit subtraction comparison
     rule (p. 44).
4. **Channel and peripherals (`ibm_s360_channel.sv`, `src/periph/*.sv`)**:
   - `SIO` while busy hung the CPU in `S_IO_WAIT`; `SIO` with an interruption
     pending overwrote and lost the pending interruption; `HIO` to another
     device gated the active burst FSM and dropped data bytes; `HIO` on a busy
     device returned CC 1 instead of CC 2 with queued residual-count
     interruption; `SIO`/`HIO` CC 1 overwrote all 8 CSW bytes instead of bytes
     4–5 only; CCW fetches omitted protection checks; `SLI` was not ignored
     when `CD=1`; `PCI` was cleared by command chaining; data-chained errors
     did not halt the device.
   - `DDR` (or any FPU op) finishing during a channel DMA cycle lost its
     1-cycle `fpu_done` pulse and hung the CPU in `S_FP_WAIT`.
   - Short-count reads on `1052`, `2311`, and `2400` hung the channel busy
     forever; offline `Sense` was rejected before CCW fetch; `2311` file mask
     bits and persistence across chains were inverted/missing; `2311`
     implemented nonexistent `0x17` instead of `0x1A` Read Home Address.
5. **Model 30 system and host UI (`system/ibm_s360_model30/`)**:
   - `STOP`/`START` asserted full CPU reset instead of pausing and resuming
     without altering PSW/GPRs (p. 125).
   - Failed `LOAD` released the CPU to execute from `0x100` instead of holding
     the `LOAD` lamp on (p. 123); `LOAD` did not reset active devices, and
     `SYSTEM RESET` wiped the 2540 card hopper.
   - The `INTERRUPT` key used timer code `0x0080` instead of `0x0040` (p. 82)
     and was lost when pressed while stopped; the interval timer never
     decremented storage location `0x50` (p. 82).
   - `ALTER`/`DISPLAY` silently aliased out-of-range addresses; `host/server.py`
     bound `0.0.0.0` with no input/Origin/Content-Type validation, allowing
     newline command injection (`00C\nQUIT`) to kill the simulator, and
     silently returned HTTP 200 on rejected `ALTER` or hopper overflow.

## Root cause — why verification missed it

1. **Shared misreadings across spec, RTL, formal properties, and testbench**:
   Tests for storage key 0, `SPM`, `HER`, `NC`/`OC`/`XC`, `ED` high-nibble sign,
   and `HIO` encoded the RTL's reading of the manual as the expected result.
   Where an external JavaScript emulator disagreed (`NC`/`OC`/`XC` CC, `SPM`,
   `HDR`/`HER`), the differential harness added `ignore_cc` or overrode the
   emulator instead of re-checking A22-6821-7.
2. **Narrow hand-picked stimulus**: Fixed-point, FPU, and decimal tests used
   small positive numbers (`SLA` only tested positive operands; `MP` never
   triggered a carry `>= 10`; `AP` never tested 1-byte operands; `CP` never
   tested two negative operands).
3. **Missing concurrency and negative-path probes**: No test issued `SIO`/`HIO`
   during an active burst, completed an FPU op during DMA, issued short-count
   reads, or pressed `STOP`/`START` and `LOAD` mid-transfer.
4. **Unchecked host API security**: `test_backend.py` only tested happy paths.

## Fix and re-verification

All 48 findings were fixed across `design/ibm_system360/` and
`system/ibm_s360_model30/`:

- Fixed all CPU, decimal, edit, FPU, channel, peripheral, Model 30 RTL, and
  `host/server.py` defects against A22-6821-7 and component manuals.
- Corrected every wrong testbench expectation and added directed regression
  tests in `tb_ibm_s360_cpu.sv` (517 checks), `tb_ibm_s360_periph.sv`, and
  `tb_ibm_s360_model30.sv` (29 checks), plus security/409 tests in
  `system/ibm_s360_model30/scripts/test_backend.py`.
- Updated formal properties (`ibm_s360_fpu_props.sv`,
  `ibm_s360_channel_props.sv`, `ibm_s360_cpu_props.sv`) and re-ran
  `./scripts/run_formal.sh` in Docker.
- Added a fast C++ Verilator randomized differential verification suite
  (`design/ibm_system360/scripts/run_diff.sh` with `fpu_diff.cpp` and
  `cpu_diff.cpp`) built from independent A22-6821-7 models:
  - **12,010** FPU cases across all 12 ops × short/long × masks (0 mismatches).
  - **1,200** exhaustive 1-byte `AP`/`SP`/`CP` pairs + thousands of randomized
    `SLA`/`SLDA`/`SPM`/`AR`/`SR`, multi-byte `AP`/`CP`/`MP`, and `NC`/`OC`/`XC`
    cases (0 mismatches).
- Re-ran lint, simulation, synthesis, formal, and Model 30 host/FST/security
  suites in `ai-hw-engineer:latest`.

## Prevention plan

1. **Never waive an independent oracle mismatch without a primary-manual quote**:
   `ignore_cc` was removed from `NC`/`OC`/`XC` in `tools/oracle/random_cases.py`;
   any future waiver must cite a verified manual page and pass a peer check.
2. **Mandatory randomized + exhaustive differential verification (`run_diff.sh`)**:
   Every arithmetic, shift, FPU, decimal, and SS change must pass `run_diff.sh`
   against independent A22-6821-7 models (not hand-picked positive-only cases).
3. **Concurrency and host-security gates**: Channel/DMA concurrency (`SIO`/`HIO`
   under load, FPU completion during DMA, short-count reads) and host API
   injection/Origin/Content-Type/409 checks are now permanent regression tests.
