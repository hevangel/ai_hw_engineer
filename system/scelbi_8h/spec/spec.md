# SCELBI 8H specification

Status: implemented as a 4 KiB profile of the shared SCELBI board
(`system/scelbi_8b/src/scelbi_8b.sv`, parameter `MEM_BYTES=4096`); see
`report/final_report.md` for the verification actually run. This folder
holds only the 8H-specific configuration, programs and host panel; the
board RTL, Intel 8008 core and bit-banger console card are shared with
the 8B system and are not duplicated here.

## Historical sources and provenance

| Source | What it documents | Use here |
|---|---|---|
| SCELBI Computer Consulting, *Description* of the SCELBI-8H/8HK (advertisement/description booklet, scelbi.com scan) | Basic 8H chassis: provisions for 256 to 4,096 words, four 1K RAM cards (#1103) max in the standard chassis, 5-card set (#1100 CPU, #1101 DBB & Output, #1102 Input, #1103 RAM, #1104 Front Panel), 6 input / 8 output ports wired (DBB capable of 16 output), 11 console switches, peripherals (oscilloscope display, ASCII keyboard, audio cassette, Model 33 teletype interface) | VERIFIED for 8H card set, chassis memory ceiling, port counts |
| SCELBI price guide (scelbi.com scan) | Starter set with 256 words; standard set with 1,024 words; deluxe with 4,096 words | VERIFIED for shipped base configurations (256 / 1,024 / 4,096 words) |
| SCELBI-8H Users Manual (scelbi.com scan), ch. 3 | Front-panel operation, "jump to itself" starter, memory diagnostic (pp. 21–27, machine-code listing p. 24), light-flasher program (p. 28) | VERIFIED; the two sample programs are transcribed and run by the RTL tests |
| SCELBI-8H Assembly Instructions (scelbi.com scan) | Wiring for up to 4,096 words on four #1103 cards; programs to run after assembly | CORROBORATED (consistent with the Description) |
| SCELBI-8B Assembly Instructions (scelbi.com scan), #1109 ROM/PROM card page | Page-select lines are provided by the **#1106 Memory Expansion Card**; a ROM/PROM card may be plugged into any memory slot | VERIFIED that the 8B adds a memory-expansion card providing page-select beyond the basic chassis |
| SIMH SCELBI notes (`Intel-Systems/scelbi/scelbi.txt`, github.com/simh/simh) | "The first version was called the 8H… The second version was called the 8B… It had all the features of the 8H, but added support for up to 16K of memory"; SCELBAL "could be run on a SCELBI or other 8008 based machine that had 8K of memory"; March 1974 QST announcement of the 8H | CORROBORATED for the 8H→8B relationship and SCELBAL's 8K floor |
| Mike Willegal, SCELBI Registry (willegal.net/scelbi/originals) | "The only significant difference is the amount of memory that each system could support. The 8H supported up to 4K of memory and the 8B, up to 16K. Except for an extra card, used to extend memory addressing and the memory cards themselves, the two systems shared the same hardware design." | CORROBORATED (independent of SIMH) |
| Mike Willegal, SCELBAL page + Mark Arnold, Tiny SCELBAL (2013) | SCELBAL needs 8K; at least one 8H was upgraded to 16K to run it; Tiny SCELBAL (2013) was written to fit a 4K 8H (~350 bytes left for user programs) | CORROBORATED for software floors; Tiny SCELBAL itself is **not verified** in this RTL (see Limitations) |
| SCELBI Monitor-Editor-Assembler (MEA) manual, © 1975 (scelbi.com scan) | MEA supplied on PROMs residing on pages 60–77 octal "for use in a SCELBI-**8B**"; requires a minimum of 4K RAM starting at page 00, additional memory beyond 4K usable | VERIFIED that MEA as documented is an 8B configuration |

No SCELBI document was copied into this repository. The manual sample
programs are short machine-code transcriptions (facts/listings) made
for the testbenches, with every deviation from the printed listing
called out below. The 8B system's SCELBAL binary and its provenance
are unchanged and are not used by the 8H profile.

Dates: 8H announced March 1974 (QST advertisement, via SIMH) —
CORROBORATED. The 8B is "from about 1975" (SIMH). No more precise
month for either is claimed.

## 8H vs 8B differences

Classification key: VERIFIED (primary SCELBI document), CORROBORATED
(two independent secondary sources agree), INFERRED (follows from
verified facts), APPROXIMATED (modelled simplification), UNKNOWN.

| Feature | SCELBI-8H | SCELBI-8B | Class |
|---|---|---|---|
| CPU | Intel 8008 (#1100 CPU card) | Intel 8008 | VERIFIED (both manuals' card sets) |
| Memory ceiling, basic chassis | 4,096 words (pages 00–17 octal), four #1103 1K RAM cards | — (system defined around the expansion) | VERIFIED (8H Description, Assembly) |
| Memory ceiling, expanded | 16K only with special expansion accessories (Description: "special memory expansion accessories will allow memory expansion to 16K words"); in practice the 8B product line superseded this | 16,384 words (pages 00–77 octal) via #1106 Memory Expansion Card + memory cards | VERIFIED (8H Description for the accessory remark; 8B Assembly for #1106) / CORROBORATED (SIMH, Willegal: 8H 4K vs 8B 16K) |
| Shipped base RAM | 256 words (starter), 1,024 words (standard), 4,096 words (deluxe) | — | VERIFIED (price guide) |
| Address decoding | DBB card (#1101) selects memory banks in the basic chassis; low address lines from the DBB card, page-select lines from the expansion card on the 8B | #1106 provides page-select lines for pages beyond the basic chassis (to page 77 octal) | VERIFIED (8B Assembly #1109 page) |
| I/O ports wired on standard chassis | 6 input, 8 output (DBB capable of 16 output) | Same card set family; console card ports as modelled by SIMH for the 8B (INP 2/5, OUT 10/14, INP 4 flags, INP 3 paper-tape per SIMH's documented map) | VERIFIED for 8H counts; CORROBORATED that the console/TTY interface card is a shared peripheral (listed for the 8H in the Description) |
| Front panel | #1104 Front Panel card (LEDs for address/data/status), 11 console switches on the chassis | Same design family | VERIFIED (Description) |
| Peripherals offered | Oscilloscope alpha-numeric display, ASCII keyboard, audio cassette interface, Model 33 teletype interface | Same interfaces documented for the 8B (MEA manual lists oscilloscope/keyboard/tape/TTY port assignments on the 8B) | VERIFIED |
| Monitor/editor software | Manual (front-panel) program loading; loaders/dumps for the peripheral interfaces | MEA on PROM pages 60–77 octal; SCELBAL (needs ≥8K) | VERIFIED |
| BASIC | No high-level language ran on a pure 4K 8H in period (per Tiny SCELBAL's own history note, written by SCELBAL's author) | SCELBAL SC1 (11,942 bytes at octal 0100) plus supplements | CORROBORATED |

The implemented 8H profile is therefore: 8008 + shared console card +
**4,096 bytes of RAM at pages 00–17 octal and nothing above** — the
deluxe/maximum basic-chassis 8H. Smaller shipped configurations
(256 / 1,024 / 2,048 bytes) are expressible by the same parameter but
are not separate test targets; see the assumption ledger.

## Memory map (implemented 8H profile)

| Pages (octal) | Addresses | Contents |
|---|---|---|
| 00–17 | 0x0000–0x0FFF | RAM (4,096 bytes). Reset vector at 0x0000. |
| 20–77 | 0x1000–0x3FFF | **Not fitted on an 8H.** Reads return 0, writes ignored (ASSUMPTION A1). |

I/O decoding is the shared console card's (see `system/scelbi_8b`):
INP 2/5 bit-banger receive, OUT 10/14 bit-banger transmit, INP 4 flag
port, INP 3 paper-tape reader. On the 8H these are the documented
teletype-interface ports (SCELBAL's INPORT 5 / OUTPORT 016 octal are
the same assignments the card carries on both systems); the
eight-output wired chassis of a basic 8H is a connector-level limit
of the standard chassis, not a different card decode (CORROBORATED;
the DBB card selects 16 output ports on both systems).

## Software compatibility

| Software | 8H (4K) | 8B (16K) | Evidence |
|---|---|---|---|
| Users Manual memory diagnostic (p. 24 listing) | **Runs** — pass halt on fitted pages; fail-halt when pointed at page 020 octal (0x1000) | Runs (page choice is the operator's) | RTL tests `tb_8h_diag` (pass pages 01 and 017 octal, fail page 020 octal) |
| Users Manual light flasher (p. 28 listing) | **Runs** — page pointer cycles as printed | Runs | RTL test `tb_8h_flash` |
| Users Manual "jump to itself" starter (ch. 3) | Runs by construction (trivial JMP; the same trampoline mechanism as the tests) | Runs | INFERRED — not a separate test target |
| SCELBAL SC1 + Shooting Stars | **Does not fit**: 11,942-byte image loaded at octal 0100 ends near 12,006, and SCELBAL requires ≥8K | Runs (existing 8B system) | VERIFIED (binary size in 8B system; SIMH/Willegal 8K floor) |
| SCELBAL supplements (math/strings) | Do not fit (same reason) | Optional on the 8B; not loaded by the 8B system either | VERIFIED |
| MEA (Monitor/Editor/Assembler) | **Does not run as documented**: PROMs live on pages 60–77 octal, which an 8H cannot address | Runs on an expanded 8B (≥4K RAM + #1109 PROM card) | VERIFIED (MEA manual) |
| Tiny SCELBAL (2013, integer, ~350-byte user area) | Designed for a 4K 8H; **not verified in this RTL** — see Limitations | Would also fit | CORROBORATED (Willegal/Arnold); UNKNOWN in this implementation |
| Paper-tape reader loader (`tb_ptr` pattern) | Card present on the shared board; no 8H-period program in our evidence set uses INP 3 | Verified on the 8B | APPROXIMATED (see A5) |

## Shared-vs-configured implementation choice

One board module (`scelbi_8b`) takes `MEM_BYTES` (default 16384).
The 8B system instantiates the default; the 8H testbenches and host
build instantiate 4096. Rationale, recorded here per the issue:

- The recorded hardware difference between the systems is exactly the
  memory-expansion card and the memory fitted behind it (Willegal:
  "only significant difference is the amount of memory"; SIMH: the 8B
  "had all the features of the 8H, but added support for up to 16K").
  A duplicated 8H board would re-verify the same console card and
  invite divergence.
- The parameter is the fitted-RAM size, which is also how shipped
  8H variants differed from each other (256 / 1K / 4K). The host
  simulator exposes the RTL's own `memory_bytes` output so a panel
  cannot mislabel the profile.
- Cost: one shared change (parameterisation + `memory_bytes` output)
  must keep the 8B suite green; `system/scelbi_8h/scripts/run_all.sh`
  therefore runs the full 8B suite after the 8H regressions.

## Assumption ledger

- **A1 (APPROXIMATED) — unpopulated memory.** Addresses ≥ MEM_BYTES
  read as 0 and ignore writes. The manuals document fitted ranges,
  not the electrical behaviour of an unselected bank (open bus,
  pull-ups, or partial decoding are all plausible on TTL boards of
  the period). Documented in the RTL (`ASSUMPTION:` comment) and
  tested as the implemented behaviour (`tb_8h_mem`, and the
  diagnostic's fail-halt at page 020 octal).
- **A2 (APPROXIMATED) — operator entry via reset trampolines.** On
  hardware the operator sets PC/H/L from the console switches (the
  manual's INTERRUPT facility). The RTL reset vector is fixed at
  address 0, so the transcribed programs carry documented
  relocations: a JMP trampoline at 0, an operator-equivalent stub
  setting H/L and jumping to the documented entry (diagnostic), the
  displaced AGAIN subroutine copied to 0x0047 with its CAL retargeted,
  and the flasher's NEWPNT entry copied to 0x0040 with START's JMP
  retargeted. Every other byte is the printed listing. See
  `scripts/prepare_8h_image.py`.
- **A3 (APPROXIMATED, shared with 8B) — console timing.** The
  bit-banger is modelled at byte level per SIMH's SCELBI model, not
  110-baud analog timing. Identical on both profiles.
- **A4 (VERIFIED program behaviour) — flasher page cycling.** The
  printed flasher cycles H through all 64 pages by design; on a
  fitted 4K 8H the LAM reads above 0x0FFF return 0 under A1 while
  the page lamps still cycle. The test asserts the cycling, which
  is the program's documented purpose.
- **A5 (APPROXIMATED) — paper-tape reader on the 8H profile.** The
  shared board includes the INP 3 reader documented by SIMH for the
  SCELBI (8B) map. The 8H's period mass-storage interface was the
  audio cassette interface; no evidence in our set places a paper-tape
  reader card in a basic 8H. It is present on the shared board for
  both profiles and used by no 8H test; flagged here rather than
  silently inherited.
- **A6 (UNKNOWN) — smaller 8H configurations.** 256/1,024/2,048-byte
  systems (starter/standard, partially populated cards) are not
  separately verified; the parameter expresses them, and A1 covers
  the unpopulated remainder. The maximum 4,096-word basic chassis is
  the implemented profile.

## Host interface

The 8H panel reuses the 8B system's HTTP server/simulator plumbing
with its own static web folder (`host/web/`). All CPU/peripheral
behaviour is RTL; JavaScript only presents state and forwards input.
Differences from the 8B panel, all presentation-level:

- Configuration is read back from the RTL (`memoryBytes` in
  `/api/state`, rendered as "RAM FITTED") — the panel cannot claim
  16 KiB on the 8H build.
- LOAD DIAGNOSTIC / LOAD FLASHER poke the manual programs through
  `/api/control` POKE, then RESET + AUTO — the host-bridge equivalent
  of front-panel loading (A2).
- The flasher image is preloaded at boot; INIT restarts it.
- Modern conveniences (identified as such, not period features):
  hex memory images instead of cassette/manual entry, POKE/PEEK from
  the browser, address trap, instruction/cycle stepping, HTTP polling
  instead of 110-baud waiting, and the glass-teletype rendering.

## Limitations

- **Tiny SCELBAL is not verified.** The 2013 Tiny SCELBAL binary is
  load-at-0 with entry at octal 0100 and places its SWITCH subroutine
  (HL↔DE exchange) at address 0, invoked by RST instructions whose
  callers (STRCP in particular) require A and B preserved across the
  call. A reset-vector bootstrap stub was attempted: a flag-guarded
  stub at 0x0FD0 that preserves SWITCH on later entries necessarily
  tests the flag through LAM, clobbering A, which broke STRCP
  (observed: SCR misrecognised, "SY" syntax error, no stored lines).
  Preserving A+B+HL+DE across an absolute flag test with only
  HL-addressed memory was not safely derivable in the timebox, so
  Tiny SCELBAL is recorded as CORROBORATED-but-unverified here
  rather than claimed. It would run on hardware via the manual
  front-panel PC load at octal 0100, which this RTL/host does not
  expose. Future work: a board-level boot-address load input would
  need its own historical justification; do not fake it in JS.
- A browser screenshot of the halted diagnostic state is committed
  (`assets/web-interface.jpg`, see README), but the panel has no
  waveform capture and none is claimed. No FPGA build, no physical
  hardware.
- The diagnostic/flasher relocations (A2) mean the test images are
  not byte-identical to a hand-loaded manual session; the differing
  bytes are enumerated in `prepare_8h_image.py`.
