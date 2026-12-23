# Zilog Z80 sources, oracle and software provenance

## Manufacturer sources

- Zilog [Z80 CPU User Manual, UM008011-0816](https://www.zilog.com/docs/z80/um0080.pdf)
  (August 2016, revision 11): architectural overview, pin functions, timing
  chapters (instruction fetch, memory read/write, I/O, bus request/acknowledge,
  interrupt request/acknowledge, non-maskable interrupt response, HALT exit),
  interrupt handling, the flag definitions, opcode tables by instruction group
  and the per-instruction descriptions with T-state counts. This is the CPU
  manual; UM0081 covers the Z80 peripheral family and is not a CPU source.
- The original 1976–1978 Zilog data books are useful cross-checks for the NMOS
  parts this design targets. They are not yet vendored; adding a dated copy with
  a SHA-256 is a phase-0 task so the pin-level contract cites a period document
  and not only a 2016 reformatting.

## Undocumented behavior

- Sean Young, *The Undocumented Z80 Documented*, version 0.91, 18 September
  2005: [PDF](http://www.z80.info/zip/z80-documented.pdf). The primary source for
  the Q latch, WZ/MEMPTR, F3/F5 tables, `SLL`, the DD-CB register copies and the
  interrupt quirks. To be vendored with a hash.
- [Z80 undocumented instructions](http://www.z80.info/z80undoc.htm)
  (Richard Spijkers 1992, updated by Jacco Bot 1996, with Bill Smythe's October
  1982 Northern Bytes article): the encoding list, tested on Z80A/Z80B/Z80H.
- [Z80 flag affection table](http://www.z80.info/z80sflag.htm): per-instruction
  flag effects including the undocumented bits. The table the RTL contract is
  generated from.
- [MEMPTR description](https://gist.github.com/0xcafed00d/17165035be8deb7a86ba082b07b47828):
  the esoteric WZ register and the flag leaks after `BIT n,(HL)` and ED-prefixed
  operations.
- [Zilog Z80 historical summary](https://en.wikipedia.org/wiki/Zilog_Z80):
  launch month, designers, transistor count, process, clock grades, first
  samples. Used only for history and date provenance, never for behavior.

## Independent oracle

- [superzazu/z80](https://github.com/superzazu/z80): complete Z80 emulator in
  C99 under the MIT license, single `z80.c`/`z80.h`, README states it passes
  both zexdoc and zexall. Same author as the `superzazu/8080` oracle already
  vendored for `amd_am9080`/`intel_8080`. Vendored unmodified at
  [commit d64fe10a2274e5e40019b1086bf7d8990cbc5f23](superzazu_z80/)
  with `roms/` and `.github/` excluded (those images carry their own licenses)
  and the nested `.git` removed. The harness refuses a modified oracle:
  `z80.c` SHA-256
  `6b4078da6ed97d730df2365257cac3def0be81c00f1f11811eebab48fab3fef7`,
  `z80.h` SHA-256
  `7711ddf25f61a36c2e734d9c953a1e017856f62556d1c653fd8bfb1af823544c`,
  `LICENSE` SHA-256
  `627d0b34fc43573657e51b060088b7971f227b37eeac16ef5d701e3d9a19daa5`.
- The oracle exposes `mem_ptr` (WZ), `r`, `i`, `iff1`/`iff2` and the separate
  `yf`/`xf` bits, which is why the differential comparison can cover the
  undocumented flag sources rather than only the visible F byte.
- Limitation to record: this oracle counts cycles at instruction granularity,
  so it cannot verify M-cycle shapes or T-state counts. The native engine's
  timing oracle is the extracted UM0080 timing table, checked by pin traces.

### Oracle use so far

`scripts/run_alu.sh` builds a Verilator model of `zilog_z80_alu`, links the
unmodified oracle, and compares 648,328 cases (edge grid plus reproducible
random operand pairs, carry-in and flag-state variants) for result and full
flag byte: **0 mismatches**. `--negative-control` perturbs every expectation by
one flag bit and reports that all 648,328 cases are rejected, which shows the
comparison can actually detect drift. The result is recorded in
[the report](../report/final_report.md).

## Instruction corpus

[SingleStepTests/z80](https://github.com/SingleStepTests/z80), MIT license,
commit `ebe1875d48f374bcfd4b505d8eb8ee751568b5f7`: 1,604 encodings with 1,000
cases each. Every case has the full state before and after, with MEMPTR and the Q
latch, and the pins at every T-state. It was generated from the Z80 core of the
ares emulator, so it is independent of superzazu/z80. It is 1.6 GB and is not
vendored:

```sh
git clone https://github.com/SingleStepTests/z80 /path/to/z80
git -C /path/to/z80 checkout ebe1875d48f374bcfd4b505d8eb8ee751568b5f7
Z80_CORPUS=/path/to/z80/v1 sh design/zilog_z80/scripts/run_corpus.sh
```

It has no case with an interrupt accepted.

## What the pinned emulator leaves out

superzazu/z80 keeps the old F5 and F3 in `LD A,I`, `LD A,R` and `IN r,(C)`, sets
only Z correctly in the block I/O group, has no Q latch, puts B on the port
address of `OUTI` before decrementing it, and writes the low byte first in
`EX (SP),HL`. The first RTL agreed with it on every point. `run_instr.sh` leaves
those flags out, and `run_isa.sh` and `run_corpus.sh` check them.

## Exercisers

| Program | Provenance | Handling |
|---|---|---|
| ZEXDOC.COM, ZEXALL.COM | Frank D. Cringle, GPL-2.0; two builds, listed below | GPL binaries are downloaded into ignored `work/`, SHA-256 recorded, never committed |
| prelim.com | Vectored through the same public suites; license recorded before use | ignored `work/`, hash-checked |
| z80test | Patrik Rak's suite for MEMPTR/WZ behavior that ZEXALL does not cover | MIT license; source at commit `c490c0ca94f1021509f8bd656b413861bd7cfb41`. Not run: it needs the sjasm assembler |

ZEXDOC checks the six documented flags only; ZEXALL checks all eight, which is
why the undocumented-F3/F5 work cannot be signed off with ZEXDOC alone.

## Historical software

- CP/M 2.2 is the period operating system the exercisers and application tests
  run under. All original Digital Research files in the CP/M family were made
  redistributable by Caldera, which is why CP/M archives are widely mirrored
  ([CP/M-86 historical note](https://en.wikipedia.org/wiki/CP/M-86)); each file
  used here is hash-recorded and its acquisition path documented before use.
- TRS-80 Model I ROM images are copyright Tandy. They are never committed: the
  dependent system issue obtains them through its provenance manifest into
  ignored `work/`. The chip-level regressions do not require them.
- Application-class software (an assembler or BASIC interpreter) is selected
  during implementation; provenance, hash and the scripted transcript go here
  before the result counts as evidence.

## Repository rule

Nothing is vendored or downloaded by this specification milestone. Each artifact
above is added with a SHA-256 in this file at the moment it is first used, and
the harness refuses to run a binary whose hash does not match.

## Software run through the CP/M harness

Binaries are downloaded into the ignored `work/cpm/` directory and checked with
these SHA-256 values before a run. Copy `zexdoc.cim` and `zexall.cim` there as
`zexdoc.com` and `zexall.com`:

| Image | Source | SHA-256 | Result |
|---|---|---|---|
| `prelim.com` | [superzazu/z80 `roms/`](https://github.com/superzazu/z80) (test image, own licence) | `3b3578f19030a4df7e25ce852f763af26053b12582a576c4dffb014aa7c590d1` | PASS |
| `8080pre.com` | [Altair Clone CPU test archive](https://altairclone.com/downloads/cpu_tests/) | `18eb3c79cba42c0718f160be6a1853cb64cdce7aa47d65780189a57bdd98c4e0` | PASS |
| `tst8080.com` | same archive (Microcosm Associates, 1980) | `9561c6fb6c99efe3de00eb77e4044fd102151058b39ac2d7bce10483838a08e7` | Fails on a Z80 by design (P/V vs parity) |
| `zexdoc.com` | [superzazu/z80 `roms/zexdoc.cim`](https://github.com/superzazu/z80) at the pinned commit, built from `zexdoc.src`, GPL-2.0 | `10b7c3972ff6765712ed160e5bd8750e4a13642f62b75711e062ef06a7f2f7b5` | complete run in progress, no result yet |
| `zexall.com` | same, `roms/zexall.cim` from `zexall.src` | `af7e5d86146d390a68440fb85668648f14a648602da29a1816d2ef11459411ae` | complete run in progress, no result yet |
| `zexdoc.com` | [agn453/ZEXALL](https://github.com/agn453/ZEXALL), GPL-2.0 | `34923a7ed82285d3038b2d54bd64899e12173eebb61f9d07b4fc72e78af2ae8f` | 67 of 67 groups in the external review (issue 291), before these fixes |
| `zexall.com` | same, GPL-2.0 | `6e2da55147a04f28d303d5da6a1e6b771557ac244653590a0f24a2d39c8537e8` | 63 of 67 in the same review: LDI, LDD and their repeating forms failed |

The two 8080 diagnostics use the same hashes already recorded by the
`intel_8080` design, which is a useful cross-check on the downloads. GPL binaries
stay in `work/` and are never committed.
