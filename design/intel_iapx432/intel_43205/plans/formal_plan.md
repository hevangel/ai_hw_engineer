# Formal Plan: intel_43205

| Property | Block | Status |
| --- | --- | --- |
| Any single data or check bit error is corrected; any single address bit error is reported as uncorrectable | ECC | Proved |
| Any double error is reported as uncorrectable; Force Bad ECC reads as syndrome 7F | ECC | Proved |
| Two words of one array never share a storage address | Address map | Proved |
| Register access rights; reserved bits read zero | Registers | Stage 2 |
| A refresh request is always served in time | Refresh | Stage 3, needs K10 |
| No grant to two modules; replies leave in request order | Bus | Stage 5 |

The Stage 1 blocks have no state, so checking one clock edge covers all inputs. The ECC result is for all words and addresses, not a sample. Triple errors can be taken for correctable ones; this is a limit of the code itself.

Engines: `abc bmc3` for proofs, because z3 does not finish on wide parity. `smtbmc --unroll z3` for cover; without `--unroll` it does not finish. A failing ECC proof gives no trace (`aigsmt none`), because z3 cannot build it.
