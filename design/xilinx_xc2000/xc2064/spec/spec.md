# Specification: Xilinx XC2064 Logic Cell Array

Member issue: [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343)
(family tracker [hevangel/ai_hw_engineer#323](https://github.com/hevangel/ai_hw_engineer/issues/323)).

This document fixes the device contract for the RTL in `src/`. Every behavior is traced to
a source in section 2; anything the sources do not state is an `ASSUMPTION` in section 7.

## 1. Overview

The XC2064 is the first member of Xilinx's Logic Cell Array (LCA) line and is generally
regarded as the first commercial FPGA. It holds an 8 x 8 array of Configurable Logic Blocks
(CLBs), 58 user Input/Output Blocks (IOBs) and a programmable interconnect, all controlled
by static configuration memory loaded from a serial or parallel bitstream at power-up.

This milestone models:

- the configuration controller: initialization, memory clear, mode selection, bitstream
  framing, 24-bit length count, synchronous start-up, daisy chain, abort, reprogram and
  power-down;
- the 160 x 71 configuration memory, loaded frame by frame;
- all 64 CLBs and 58 IOBs, each configured from its bits in that memory;
- the PLCC-68 pin assignment.

It does **not** decode the programmable interconnect from the bitstream (section 8).

## 2. Sources

| Ref | Document | Use |
|---|---|---|
| S1 | Regis McKenna Inc. for Xilinx, press release XX-105 "Xilinx develops new class of ASIC", hold for release until 1 November 1985 (bitsavers `components/xilinx/fpga/XC2000/Xilinx_XC2064_Press_Release_OCR.pdf`) | introduction date, 64 CLBs / 58 IOBs, 12 ms reconfiguration, availability and price |
| S2 | Xilinx, *Programmable Gate Array Design Handbook*, first edition, 1986, XC2064/XC2018 data sheet pp. 1-8..1-46 (bitsavers `_dataBooks/1986_Xilinx_Programmable_Gate_Array_Design_Handbook_First_Edition.pdf`) | primary architecture, configuration and start-up contract |
| S3 | Xilinx, *Programmable Gate Array Data Book*, 1988, order 0010048-01 (bitsavers `_dataBooks/`) | bitstream framing figure and MAKEBITS length-count rule (XC3000 section, family-compatible format per S2) |
| S4 | Xilinx, "XC2000 Logic Cell Array Families" data sheet, pp. 2-185..2-228 (bitsavers `fpga/XC2000/XC2000FM.PDF`, 1990s edition) | pin descriptions and the XC2064 PLCC-68 configuration pin table |
| R1 | Ken Shirriff, "Reverse-engineering the first FPGA chip, the XC2064", righto.com, September 2020 | die structure, 160 x 71 memory, tile layout |
| R2 | `github.com/shirriff/xc2064` @ `4d35c218f50c1e340158c19d877eaa078751f888`: `html/XC2064-def.txt` (bit map credited to Geoff Body), `html/*.js` decoder, `obsolete/test/TEST1.RBT` and `TEST1.LCA` | bit positions of every CLB/IOB field; an XACT 5.1.0 bitstream and the XACT design that produced it |

S1-S4 are manufacturer documents. R1-R2 are third-party reverse engineering. The XACT
TEST1 pair inside R2 is output of the manufacturer's own development system and is used as
the independent oracle for bit meanings. `scripts/fetch_refs.sh` downloads the R2 files at
the pinned commit and checks their SHA-256 digests; they are not committed because R2 has no
redistribution license.

## 3. Member ledger and device profile

| Part | Evidence | Status here |
|---|---|---|
| XC2064 | S1 (introduced 1 Nov 1985), S2, S4: 64 CLBs (8 x 8), 58 user I/O, 160 frames, "12,038" configuration bits | **this profile** |
| XC2064-1 / XC2064-2 | S2 has a separate "XC2064-1 / XC2064-2" data sheet (speed/temperature grades) | same logic; timing not modeled |
| XC2064-50/-70/-100/-130 | S4 ordering table (toggle-rate grades) | same logic; timing not modeled |
| XC2064L | S4: 3.3 V version ("ZERO+", introduced 1993) | same logic; electrical not modeled |
| XC2018 | S1/S2/S4: 100 CLBs (10 x 10), 74 user I/O, 197 frames, 17,878 bits | separate member (family issue) |

Packages: S4 lists PC44, PC68 and PG68 for the XC2064 (PD48 appears in the S2 pin
tables). This profile models the **PLCC-68** pinout (S4 "XC2064 Configuration Pin
Assignments"), the package of the XACT TEST1 design (`Design 2064LPC68`).

Discrepancy: S2/S4 give 12,038 configuration bits, but the XACT 5.1.0 bitstream TEST1.RBT
holds 12,048 bits: a 40-bit header, 160 frames of 75 bits, a 4-bit postamble and padding to
a byte boundary, with length count 12,045 = 40 + 12,004 + 1 (the S3 MAKEBITS rule
"40-bit preamble + program data + 1 per daisy-chain device"). The model follows the
bitstream structure; the 12,038 figure is recorded as unexplained.

### 3.1 Pins (PLCC-68, S4)

| Pin | Function |
|---|---|
| 1, 35 | GND |
| 18, 52 | VCC |
| 10 | PWRDWN (active Low) |
| 25 | M1 (RDATA after configuration, not modeled) |
| 26 | M0 (RTRIG after configuration, not modeled) |
| 44 | RESET (active Low) |
| 45 | DONE/PROG (open drain) |
| 60 | CCLK |
| all other 58 | user I/O; during configuration: M2 = 27, HDC = 28, LDC = 30, RCLK = 57, DIN/D0 = 58, DOUT = 59, D1..D7 = 56, 54, 51, 50, 48, 42, 41, CS0/CS1/CS2/WRT = 50/51/54/56, A0..A15 = 61, 62, 63, 64, 66, 68, 3, 5, 7, 9, 8, 6, 4, 2, 67, 65; XTL1 = 46, XTL2 = 43 |

### 3.2 RTL ports (`xc2064`)

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | model reference clock standing in for the internal sampling oscillator |
| `por_n` | in | 1 | model of the internal power-on reset circuit |
| `pad_in` | in | [68:1] | level at each package pin |
| `pad_out`, `pad_oe` | out | [68:1] | device pin driver; DONE is open drain (drives Low only) |
| `pad_pullup` | out | [68:1] | internal weak pull-ups (user I/O during configuration, CCLK, DONE option) |
| `clb_a`..`clb_k` | in | 64 each | CLB block pins A, B, C, D, K (index = row*8 + column, AA = 0) |
| `clb_x`, `clb_y`, `clb_q` | out | 64 each | CLB outputs X, Y and the storage output |
| `iob_o`, `iob_ts` | in | 58 each | IOB block pins O and TS (IOB index = ascending pin order) |
| `iob_i` | out | 58 | IOB block pin I |
| `io_clk` | in | 4 | edge I/O clocks: top, right, bottom, left |
| status | out | | `operating`, `cfg_mode`, `cfg_mem_full`, `cfg_length`, `cfg_count`, `gsr`, `gts`, `cfg`, decoded `clb_cfg`/`iob_cfg`/`glb_cfg` |

### 3.3 Routing-abstracted fabric

Because the interconnect is not decoded (section 8), the block pins are ports. A harness
(the testbench) plays the role of the routing. This is a modeling boundary, not a device
feature.

## 4. Functional description

### 4.1 Configuration (S2 pp. 1-20..1-25, S3 Figs. 19-20, S4)

1. **Initialization.** After power-on the device times out (S2: 15-35 ms, 60-140 ms when
   the mode pins select a master mode), then clears the configuration memory (S2: about 160
   internal clock cycles). RESET Low delays the start. User I/O are high impedance with
   weak pull-ups; HDC is High and LDC Low.
2. **Mode selection.** M2:M1:M0 are sampled when configuration begins (S2 Fig. 14):
   000 master serial, 100 master parallel low (addresses from 0000 up), 110 master
   parallel high (from FFFF down), 101 peripheral, 111 slave serial.
3. **Bitstream.** Dummy 1s; preamble code `0010`; 24-bit length count, MSB first; at least
   four dummy 1s; 160 frames, each a `0` start bit, 71 data bits and two or more `1` stop
   bits; a postamble of at least four 1s (S2 Fig. 13). Parallel bytes are serialized least
   significant bit (D0) first (S2 p. 1-22). Data bit *p* of frame *f* is configuration bit
   *f* x 71 + *p*.
4. **Clocking.** Slave: DIN sampled on each rising CCLK. Master: the device generates CCLK
   (parallel modes: eight CCLKs per address). Peripheral: one bit from D0 per write cycle,
   clocked by the removal of the CS0 & CS1 & CS2 & WRT assertion (S4).
5. **Length count and start-up.** A 24-bit counter starts at 0 and counts configuration
   clocks. When it reaches LC-2 the internal logic becomes active from its reset state; at
   LC-1 the configured I/O becomes active and HDC/LDC are released; at LC DONE/PROG is
   released (S2 p. 1-20, p. 1-25). If the memory is not full the counter continues (S2:
   "will cycle through an additional complete count").
6. **Daisy chain.** The preamble and length count pass to DOUT; DOUT is High while the
   device loads its own frames; afterwards data passes through. Data is taken on rising and
   driven on falling CCLK edges (S3). A downstream slave therefore sees the stream one clock
   later, which the "+1 per device" in the length count absorbs.
7. **Abort and reprogram.** RESET Low during configuration aborts and returns to clearing
   (S3: three internal clock cycles). After configuration, RESET Low asynchronously resets
   all CLB and IOB storage and does not reconfigure (S4); a High-to-Low transition on
   DONE/PROG clears the memory and starts a new configuration (S4).
8. **Power-down.** PWRDWN Low stops activity: storage reset, outputs three-stated, inputs
   read High, configuration retained; DONE is Low for two internal clocks after PWRDWN
   returns High (S4).

### 4.2 CLB (S2 pp. 1-11..1-13, Figs. 4-6)

Inputs A, B, C, D and clock K; outputs X and Y. The combinational section is one function
of four variables, two functions of three variables, or two 3-variable functions
dynamically selected by B ("Base F", "Base FG", "Base FGM" in XACT). Variables come from
A, B, C, D and the storage output Q, never Q and D together. The storage element is an
edge-triggered D flip-flop or a level-sensitive D latch with data from F; its clock/enable is
K, C or G with selectable sense; asynchronous active-High SET (from A or F) and RESET (from D
or G) are separately enabled, RESET dominant; storage is reset by the RESET pin and by
initialization. X and Y each select F, G or Q.

### 4.3 IOB (S2 p. 1-11, Fig. 3)

The pad input drives a D flip-flop and a multiplexer; a bit selects the direct or registered
path to block pin I. IOBs along one edge share a clock. IOB flip-flops are reset during
configuration and by RESET. The output buffer, driven by O, is ON, OFF or controlled by TS
(TS High disables it).

## 5. Modeling conventions

- **Reference clock.** `clk` stands in for the internal oscillator (S2: 0.5-1.5 MHz) and
  samples all configuration pins through two-flop synchronizers. Slave CCLK High and Low
  phases and peripheral write strobes must therefore last at least three `clk` periods.
  Master CCLK is `clk` / (2 x `MASTER_CCLK_DIV`).
- **Time-outs** are parameters (`POR_CYCLES`, `MASTER_POR_MULT`); the clear phase takes one
  `clk` per frame (160).
- **User logic is asynchronous**, as on the device: CLB flip-flops are clocked by their own
  effective clock, latches are level-sensitive, and the Q -> F -> latch path is a real
  combinational loop. A configuration whose feedback oscillates on silicon also oscillates
  in simulation.
- **Pins** are digital levels; thresholds, drive strength, pull-up strength and the open
  drain are represented only by enables.

## 6. Configuration bit encoding

Positions of every field are taken from R2 (`XC2064-def.txt`) by
`scripts/gen_cfg_map.py`, which emits `src/xc2064_cfg_map.sv`. Polarity is given against the
stored bit `r` (the value in the bitstream). "inv" means the field is `~r`.

| Field (`clb_cfg_t`) | def-file label (per CLB *tt*) | Polarity | Meaning |
|---|---|---|---|
| `lut_f[k]`, `lut_g[k]` | `Logic Table: 1/2 Bit: k` | inv | table entry for index k = in1 + 2·in2 + 4·in3 |
| `f_in1_a` | `Logic Table: 1 Mux A/B` | inv | variable 1 = A (else B) |
| `f_in2_b` | `Logic Table: 1 Mux B/C` | inv | variable 2 = B (else C) |
| `f_in3_c`, `f_in3_d` | `Logic Table: 1 Mux C/D/Q Bit: 0 / 1` | inv | variable 3 = C / D, neither = Q |
| `g_*` | `Logic Table: 2 ...` | inv | same for G |
| `sep_fg` | `BASE FG` | inv | 1 = two independent tables (Base FG) |
| `latch` | `Select Latch/FF` | inv | 1 = latch |
| `clk_en` | `CLK enable` | inv | storage clock used |
| `clk_sel_c` | unlabeled `CLB tt` bit | inv | clock from C (else K-pin multiplexer) |
| `clk_inv` | `CLK Invert` | inv | clock inversion control (see A3) |
| `k_mux[1:0]` | `tt.K MuxBit: 1/0` | inv | K-pin multiplexer; 0 selects internal G (A4) |
| `set_en` | `Set-Enable` | **r** | SET enabled |
| `set_sel_f` | `Set A/F` | inv | SET from F (else A) |
| `res_en` | `Reset-Enable` | inv | RESET enabled |
| `res_sel_g` | `Reset D/G` | inv | RESET from G (else D) |
| `x_sel_g`, `x_sel_f` | `tt.X G`, `tt.X F/M or Q` | inv | X = G, else F, else Q |
| `y_sel_g`, `y_sel_f` | `tt.Y G`, `tt.Y F/M or Q` | inv | Y = G, else F, else Q |

| Field (`iob_cfg_t`) | def-file label (per pin *Pn*) | Polarity | Meaning |
|---|---|---|---|
| `in_reg` | `Pn.I PAD/Latched` | r | I = registered input |
| `tri_ctl` | `Pn.T MuxBit: 0` or unlabeled `IOB Pn` | r; inv on the left edge (P11-P24) | buffer under TS control |
| `buf_on` | `Pn.T MuxBit: 1` | r; inv for P2, 4, 6, 8, 61, 63, 65, 67, P46-P59 and P28, 30, 32, 34, 37, 39, 41, 43 (A10) | buffer always on (when not under TS control) |

Global (`glb_cfg_t`): `done_pullup` = inv `DONE pin Pullup/No Pullup`; `ttl_inputs` =
r `TTL/CMOS level Inputs`; readback enable/once from the two readback bits (readback itself
is not modeled).

The polarities and every row above were checked against XACT: the configuration that the RTL
decodes from TEST1.RBT agrees with TEST1.LCA in 1,264 of 1,264 checks (report section 3).

## 7. Assumption ledger

| ID | Assumption | Evidence / status |
|---|---|---|
| A1 | If both C and D are selected as a table's third variable, C is used. | Not produced by XACT; excluded from tests and formal. |
| A2 | In Base F / FGM, B = 1 selects the F table and B = 0 the G table. | Base F pinned by TEST1 4-variable equations (HF, HH, AC ...); FGM polarity follows the same hardware, unverified separately (R2 decoder agrees). |
| A3 | Effective clock = source XOR `clk_inv` XOR (source is G); the flip-flop captures on its rising edge, the latch is transparent while it is Low. | A fit to all ten TEST1 storage configurations (FF and latch, C/K/G, with and without NOT); consistent with R1's description of the master/slave flip-flop. Absolute polarity follows XACT naming (unmarked = rising / active-High). |
| A4 | K-pin multiplexer code 0 selects the CLB's own G as clock. | TEST1 blocks with CLK:G have code 0, CLK:K has a non-zero code. |
| A5 | With the clock disabled the flip-flop is never clocked and the latch stays closed. | S2: "If the storage element is not used, it is disabled." |
| A6 | If both the G and F/Q selections of an output are set, G drives it. | Not produced by XACT; excluded from tests. |
| A7 | IOB input flip-flops capture on the rising edge of their edge clock. | S2 calls it edge-triggered; sense and the edge-clock multiplexer are interconnect (not modeled). R2 labels the bit "Latched"; S2/S4 say flip-flop, which is followed. |
| A8 | Clearing writes 1 to every configuration cell. | R2: unused cells are 1 and routing switches are active on 0, so 1 is the all-off state. Not observable before DONE. |
| A9 | A bit that breaks the `0010` preamble code restarts the preamble search. | Sources do not describe error handling. |
| A10 | The ON/OFF bit of the output buffer is stored inverted for IOBs whose routing arm faces right (top-right, right edge, bottom-right). | OFF encoding observed for all 58 IOBs and ON for P7 in TEST1; ON for the other groups is inferred by symmetry. R2's decoder used one polarity for all IOBs and disagrees with XACT here. |
| A11 | The peripheral-mode CCLK output pulses Low for three `clk` periods after each write, and the pulse of the final write completes after DONE. | S2 only says CCLK is "produced from the chip select and write strobe timing". |

## 8. Unsupported and out of scope

- **Interconnect from the bitstream**: PIPs, 8-pin switch matrices, long lines, direct
  connections, global and alternate clock buffers, bidirectional repowering buffers and the
  K/O/T/edge-clock multiplexers. Their bits are loaded and visible on `cfg` but unused.
- Readback (M0/RTRIG, M1/RDATA), the crystal oscillator, battery back-up behavior.
- Timing, electrical levels, TTL/CMOS thresholds and speed grades.
- No physical or silicon-equivalence claim is made from RTL tests.
