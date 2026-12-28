# CVAX 78034 Testplan
- Verilator 5.054 `--lint-only -Wall`: 0 warnings.
- Suite A (8 directed programs vs SIMH KA655): addressing modes, B/W/L ALU, Q/shifts/EMUL/EDIV, branches/loops/CASE/INDEX, subr/CALL/RET, MOVC3/5 + INSQUE/REMQUE/ADAWI, F/D/G CFPA, and `a_cvax_strings_iprs` (`CMPC3`, `CMPC5`, `LOCC`, `SKPC`, `SCANC`, `SPANC`, `SID`, `CADR`, `MSER`).
- Suite B (5 cache-on `CADR=0xF0` + `wait=2` invariance tests): bit-exact vs SIMH AND assert `cache_hits > 0`.
- Suite C (200 randomized differential fuzz programs vs SIMH, seed `20261226`).
- Suite D (7 realistic VAX programs): Sieve (cached), Fib+Sort, Queue+String Tokenizer (all 6 CVAX string ops), Bitfield Codec, Sci Math (`POLYF/D/G`+`ACBF`), MMU (28-entry TB stress >12 pages + `P0/P1/S0` + `ACV/TNV` + `CHMK/REI` + `SIRR`), RTL-only `SCB 0xC8` + HW IRQ.
- Yosys 0.71 `read_slang` synthesis: `check -assert`, 0 problems.
