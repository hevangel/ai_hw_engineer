# DEC CVAX 78034 (`DC341` / `DC580`) Specification

## 1. Purpose and Scope

Synthesizable SystemVerilog model of DEC's second-generation CMOS VAX CPU,
**CVAX 78034 (`DC341`)** and its functionally identical optical shrink **CVAX-60
(`DC580`)**, paired with [`dec_78134`](../../dec_78134/README.md) (CFPA).

Primary sources:
- Fox et al., *The CVAX 78034 Chip, a 32-bit Second-generation VAX Microprocessor*, *DTJ* No. 7, Aug 1988, pp. 95–106.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- Bob Supnik, *CVAX (1987)* (`https://simh.trailing-edge.com/semi/cvax.html`).

## 2. CVAX Microarchitecture & Differentiators vs MicroVAX 78032

| Feature | MicroVAX 78032 (`DC333`) | CVAX 78034 (`DC341` / `DC580`) |
| --- | --- | --- |
| `SID` (IPR `62`) | `0x0800_0001` | **`0x0A00_0006`** (SIMH KA655 verified) |
| On-chip I/D cache | None | **1 KB physical write-through, 2-way set-associative** (64 sets × 2 ways × 8-byte blocks) |
| Cache CSRs | None | **`CADR` (IPR `37`)** 8-bit `0xFF` (`S2E=7, S1E=6, ISE=5, DSE=4`), **`MSER` (IPR `39`)** W1C |
| Translation Buffer | 8 entries | **28 entries**, fully associative |
| Prefetch queue | 8 bytes | **12 bytes** (fetches when `count <= 8`) |
| Hardware string ops | `MOVC3`, `MOVC5` | `MOVC3`, `MOVC5` + **`CMPC3` (`29`), `SCANC` (`2A`), `SPANC` (`2B`), `CMPC5` (`2D`), `LOCC` (`3A`), `SKPC` (`3B`)** |
| Companion FPA | `78132` (`DC337`) | **`78134` (`DC513`/`DC581`)** — 16b/cyc mul, 2b/cyc div |

## 3. CVAX String Instructions (Verified on SIMH `/usr/bin/vax` KA655)

- **`CMPC3` (`0x29`):** `(len.rw, src1.ab, src2.ab)` — compares bytes; leaves `R0=R2=remaining`, `R1=addr1`, `R3=addr2`; sets `N=(s1<s2 signed)`, `Z=(eq)`, `V=0`, `C=(s1<s2 unsigned)`.
- **`CMPC5` (`0x2D`):** `(len1.rw, src1.ab, fill.rb, len2.rw, src2.ab)` — compares with shorter string padded by `fill`; leaves `R0=rem1`, `R1=addr1`, `R2=rem2`, `R3=addr2`.
- **`LOCC` (`0x3A`):** `(char.rb, len.rw, addr.ab)` — scans until byte equals `char`; leaves `R0=remaining (0 if miss)`, `R1=addr`, `Z=(R0==0)`, `N=V=C=0`.
- **`SKPC` (`0x3B`):** `(char.rb, len.rw, addr.ab)` — scans until byte differs from `char`; leaves `R0=remaining (0 if miss)`, `R1=addr`, `Z=(R0==0)`, `N=V=C=0`.
- **`SCANC` (`0x2A`):** `(len.rw, addr.ab, tbl.ab, mask.rb)` — scans until `(tbl[byte] & mask) != 0`; leaves `R0=remaining`, `R1=addr`, `R2=0`, `R3=tbl`, `Z=(R0==0)`, `N=V=C=0`.
- **`SPANC` (`0x2B`):** `(len.rw, addr.ab, tbl.ab, mask.rb)` — scans until `(tbl[byte] & mask) == 0`; leaves `R0=remaining`, `R1=addr`, `R2=0`, `R3=tbl`, `Z=(R0==0)`, `N=V=C=0`.

## 4. SCB Vector Table (Verified on SIMH `/usr/bin/vax`)

`0x10` `PRIVINST`, `0x14` `XFC`, `0x18` `RESOP`, `0x1C` `RESADDR`, `0x20` `ACV`,
`0x24` `TNV`, `0x28` Trace, `0x2C` `BPT`, `0x34` `ARITH` (`1=IOVF, 2=IDIVZ, 8=FOVF, 9=FDIVZ, 10=FUVF`),
`0x40..0x4C` `CHMK/E/S/U`, `0x80+4*ipl` SWI `1..15`, `0xC8` Emulated instruction.

## 5. Assumption Ledger

| ID | Unpinned detail | Assumption | Verification |
| --- | --- | --- | --- |
| `A-CVAX-1` | External multiplexed pin-bus timing / parity | Synchronous transaction-level DAL bus (`dal_req`/`dal_ack`/`dal_lock`) | Wait-state suite (`wait=2`) |
| `A-CVAX-2` | 1 KB cache tag invalidation & replacement | Write-through no-write-allocate; tag flush on reset or `CADR` enable transition; round-robin way replacement | `dec_78034_cache` formal + cache-on SIMH suite |
| `A-CVAX-3` | `CADR` bit semantics | `S2E=bit7` (way 1), `S1E=bit6` (way 0), `ISE=bit5` (I-stream), `DSE=bit4` (D-stream); low bits writable (`0xFF` mask matching SIMH) | `a_cvax_strings_iprs` vs SIMH + formal |
| `A-CVAX-4` | `MSER` error reporting | IPR `39` implemented as W1C register (reads `0` with no errors, matching SIMH) | `a_cvax_strings_iprs` vs SIMH |
| `A-CVAX-5` | `LDPCTX`/`SVPCTX` PCB layout | Minimal stack-pointer subset (`KSP/ESP/SSP/USP` at PCB offsets `0..12`) | Documented boundary |
