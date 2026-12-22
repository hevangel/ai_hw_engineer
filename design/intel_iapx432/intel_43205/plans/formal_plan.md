# Formal Plan: intel_43205

| Property | Block | Status |
| --- | --- | --- |
| Any single data or check bit error is corrected; any single address bit error is reported as uncorrectable | ECC | Proved |
| Any double error is reported as uncorrectable; Force Bad ECC reads as syndrome 7F | ECC | Proved |
| Two words of one array never share a storage address | Address map | Proved |
| Reserved bits read zero; identity changes only in INIT or, for one bit, by Toggle | Registers | Proved |
| Software cannot change the bus state unless Diagnostic bit 12 is set | Registers | Proved |
| A warm start keeps the registers named on C-14; bad parity can only be left through INIT | Registers | Proved |
| A new ECC error is never lost, whatever software writes in that clock | Registers | Proved |
| No timed refresh is lost, if the storage controller starts it within 40 clocks and ends any cycle within 30 | Refresh | Proved |
| Address and kind of a cycle hold until it ends; each cycle moves the address by one | Refresh | Proved |
| Only correctable words are written back, and only with scrubbing enabled; reports only with an empty log | Refresh | Proved |
| The controller becomes idle within 22 clocks from any power-up state; no cycle is longer than 11 | Storage | Proved |
| A timed refresh starts as soon as the running cycle ends, so the limits of 40 and 30 clocks above hold | Storage | Proved |
| WE only with permission: after a good check, or with an uncorrectable error only if Diagnostic bit 9 is 0; at most once a cycle; never on a read | Storage | Proved |
| MCU and array never drive SLAD together; RAS is off for two clocks between cycles | Storage | Proved |
| No grant to two modules; replies leave in request order | Bus | Stage 5 |

The register, refresh and storage properties are proved by induction (`smtbmc --unroll z3`).

The Stage 1 blocks have no state, so checking one clock edge covers all inputs. The ECC result is for all words and addresses, not a sample. Triple errors can be taken for correctable ones; this is a limit of the code itself.

Engines: `abc bmc3` for proofs, because z3 does not finish on wide parity. `smtbmc --unroll z3` for cover; without `--unroll` it does not finish. A failing ECC proof gives no trace (`aigsmt none`), because z3 cannot build it.
