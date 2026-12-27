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
| The MCU never drives the bus together with another node, if the others follow the rules of US 4,480,307 | Bus | Proved |
| Each accepted request is owed exactly one reply unless it times out; replies leave in request order | Bus | Proved |
| A reply has the frame that every other node sees, with good parity | Bus | Proved |
| The lock is only ever held for an answered RMW read, or one about to be answered, also when a report stops the bus at any moment | Bus | Proved |
| When a report stops the bus, only requests that a partner may have finished are kept; nothing is driven until the bus runs again | Bus | Proved |
| Two nodes that start together both receive the higher report on time, with a good or stuck second copy; with equal reports also if one copy dies | Report line | Proved for all message pairs, 32 clocks from idle |
| Every event leads from a legal bus state to a legal one; a second Interchange undoes the first; no back-up bus without a partner | Bus switch | Proved |

The register, refresh, storage and bus properties are proved by induction (`smtbmc --unroll z3`).

The pad logic of `intel_43205` uses two clocks and three edges and has no proofs; only simulation covers it.

The Stage 1 blocks have no state, so checking one clock edge covers all inputs. The ECC result is for all words and addresses, not a sample. Triple errors can be taken for correctable ones; this is a limit of the code itself.

Engines: `abc bmc3` for proofs, because z3 does not finish on wide parity. `smtbmc --unroll z3` for cover; without `--unroll` it does not finish. A failing ECC proof gives no trace (`aigsmt none`), because z3 cannot build it.

The reporting phases (`errors`) and the checker have no proofs; only simulation covers them.

The bus proof replaces the queued data with arbitrary values (`cutpoint`). None of its properties depend on the data; the simulation checks it.
