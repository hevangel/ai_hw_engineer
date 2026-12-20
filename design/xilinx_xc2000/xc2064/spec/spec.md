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

The model covers:

- the configuration controller: initialization, memory clear, mode selection, bitstream
  framing, 24-bit length count, synchronous start-up, daisy chain, abort, reprogram and
  power-down;
- the 160 x 71 configuration memory, loaded frame by frame;
- all 64 CLBs and 58 IOBs, each configured from its bits in that memory;
- the programmable interconnect (switch matrices, PIPs, single-length segments, the fifth
  vertical line, Long Lines, direct connections, the GCLK/ACLK clock buffers, the I/O edge
  clocks and the CLB/IOB input multiplexers), also configured from that memory (section 9);
- readback of the configuration through M0/RTRIG, CCLK and M1/RDATA (section 4.4);
- the crystal oscillator amplifier on XTL1/XTL2 feeding ACLK (section 4.5);
- the PLCC-68 pin assignment;
- an interconnect delay model calibrated against XACT, with a timing-simulation mode
  (section 10).

## 2. Sources

| Ref | Document | Use |
|---|---|---|
| S1 | Regis McKenna Inc. for Xilinx, press release XX-105 "Xilinx develops new class of ASIC", hold for release until 1 November 1985 (bitsavers `components/xilinx/fpga/XC2000/Xilinx_XC2064_Press_Release_OCR.pdf`) | introduction date, 64 CLBs / 58 IOBs, 12 ms reconfiguration, availability and price |
| S2 | Xilinx, *Programmable Gate Array Design Handbook*, first edition, 1986, XC2064/XC2018 data sheet pp. 1-8..1-46 (bitsavers `_dataBooks/1986_Xilinx_Programmable_Gate_Array_Design_Handbook_First_Edition.pdf`) | primary architecture, configuration and start-up contract |
| S3 | Xilinx, *Programmable Gate Array Data Book*, 1988, order 0010048-01 (bitsavers `_dataBooks/`) | bitstream framing figure and MAKEBITS length-count rule (XC3000 section, family-compatible format per S2) |
| S4 | Xilinx, "XC2000 Logic Cell Array Families" data sheet, pp. 2-185..2-228 (bitsavers `fpga/XC2000/XC2000FM.PDF`, 1990s edition) | pin descriptions and the XC2064 PLCC-68 configuration pin table |
| S5 | Xilinx application brief "Reading Back LCA Configuration Programs", in S2 pp. 2-128..2-131 | readback framing, data sense, options |
| R1 | Ken Shirriff, "Reverse-engineering the first FPGA chip, the XC2064", righto.com, September 2020 | die structure, 160 x 71 memory, tile layout |
| R2 | `github.com/shirriff/xc2064` @ `4d35c218f50c1e340158c19d877eaa078751f888`: `html/XC2064-def.txt` (bit map credited to Geoff Body), `html/*.js` decoder, `obsolete/test/TEST1.RBT` and `TEST1.LCA` | bit positions of every CLB/IOB field; an XACT 5.1.0 bitstream and the XACT design that produced it |
| R3 | `github.com/swittlich/prjfreeman` @ `4b56f528d17056d35565ab71f212fdccba5c0c30` (ISC, (C) 2026 Sebastian Wittlich): `xc2064db` routing graph built from R2's bit map and decoder tables; its author reports bitstreams verified on a real XC2064-70 (PC68) and bit-identical to XACT MAKEBITS in 44 runs | routing graph (section 9) |
| R4 | `github.com/rates37/openxc2064` @ `db348a02ba11e38e903714e2475c296795f5925a` (MIT): nine bitstreams generated with Xilinx XACT | interconnect oracle (section 9) |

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

Discrepancy: S2/S4 give 12,038 configuration bits, whereas XACT 5.1.0 TEST1.RBT holds
12,048 bits: a 40-bit header, 160 frames of 75 bits, a 4-bit postamble and padding to a byte
boundary, with length count 12,045 = 40 + 12,004 + 1 (the S3 MAKEBITS rule "40-bit preamble +
program data + 1 per daisy-chain device"). S2 p. 2-129 explains the 12,038 figure: that
example uses a 36-bit header, giving a 12,040-bit stream with a length count of 12,038 (two
less), followed by three additional clocks to complete start-up. The model follows the
bitstream framing and length-count header.

### 3.1 Pins (PLCC-68, S4)

| Pin | Function |
|---|---|
| 1, 35 | GND |
| 18, 52 | VCC |
| 10 | PWRDWN (active Low) |
| 25 | M1 (RDATA during readback, section 4.4) |
| 26 | M0 (RTRIG during readback, section 4.4) |
| 44 | RESET (active Low) |
| 45 | DONE/PROG (open drain) |
| 60 | CCLK |
| all other 58 | user I/O; during configuration: M2 = 27, HDC = 28, LDC = 30, RCLK = 57, DIN/D0 = 58, DOUT = 59, D1..D7 = 56, 54, 51, 50, 48, 42, 41, CS0/CS1/CS2/WRT = 50/51/54/56, A0..A15 = 61, 62, 63, 64, 66, 68, 3, 5, 7, 9, 8, 6, 4, 2, 67, 65; XTL1 = 46, XTL2 = 43 |

### 3.2 RTL ports (`xc2064_blocks`; the full chip `xc2064` has the pin, clock and status ports only)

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

### 3.3 Block pins

`xc2064_blocks` exposes the CLB/IOB block pins so that the block-level tests can drive
them directly. In the full chip `xc2064` they are driven by `xc2064_route` (section 9); its
ports are `clk`, `por_n`, the pad vectors, and observation outputs (`operating`,
`route_settled`, `clb_x/y/q`, `iob_i`, `cfg`).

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
   clocks. When it reaches the length count (LC) with the memory full, start-up runs over
   the following three configuration clocks (S2 pp. 1-20, 1-24, 1-25, 2-129; S3 Fig. 19;
   R3 hardware measurement on XC2064-70): at LC+1 the internal logic becomes active from its
   reset state, at LC+2 the configured I/O becomes active and HDC/LDC are released, and at
   LC+3 DONE/PROG is released. If the memory is not full when the counter reaches LC, the
   counter continues (S2: "will cycle through an additional complete count").
6. **Daisy chain.** The preamble and length count pass to DOUT; DOUT is High while the
   device loads its own frames; afterwards data passes through. Data is taken on rising and
   driven on falling CCLK edges (S3). A downstream slave therefore sees the stream one clock
   later, which the "+1 per device" in the length count absorbs.
7. **Abort and reprogram.** RESET Low during configuration aborts and returns to clearing
   (S3: three internal clock cycles). After configuration, RESET Low asynchronously resets
   all CLB and IOB storage and does not reconfigure (S4); a High-to-Low transition on
   DONE/PROG confirmed over three consecutive internal sampling cycles (S2 p. 1-26: 2-3
   cycles) clears the memory and starts a new configuration (S4).
8. **Power-down.** PWRDWN Low during user operation stops activity: storage reset, outputs
   (including the XTL1 oscillator driver) three-stated, oscillator input to ACLK suspended,
   inputs read High, configuration retained; DONE is Low for two internal clocks after
   PWRDWN returns High (S2 p. 1-26, S4).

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

### 4.4 Readback (S2 pp. 1-25, 1-30, 1-44; S5)

After configuration, with DONE High, a Low-to-High transition on M0/RTRIG starts a readback
if the configuration option allows it (on command, once after each configuration, or never).
CCLK is then an input that clocks the data out on M1/RDATA: a dummy clock cycle, two dummy
bits, then the 160 frames in loading order, each followed by a 0 stop bit and, except after
the last, a 1 start bit; after the final stop bit RDATA is not driven. The data are the stored
cells, i.e. the complement of the programming bits. Readback does not disturb operation; a
reprogram ends it.

### 4.5 Crystal oscillator (S2 p. 1-17, Fig. 10; S4)

An inverting amplifier between XTL2 (P43, input) and XTL1 (P46, output), associated with the
ACLK buffer, forms a Pierce oscillator with an external crystal. It is selected by the ACLK
input multiplexer (code 63, R3/MAKEBITS), runs as soon as that code is loaded ("active before
configuration is complete"), drives XTL1 in place of the IOB, and is connected to ACLK when
configuration completes.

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
r `TTL/CMOS level Inputs`; `readback_en` and `readback_once` from the two readback bits
(section 4.4, A20).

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
| A9 | A bit that breaks the `0010` preamble code restarts the preamble search and is discarded (so a stray `0` immediately before `0010` can hide the preamble). | Sources do not describe error handling. |
| A10 | The ON/OFF bit of the output buffer is stored inverted for IOBs whose routing arm faces right (top-right, right edge, bottom-right). | OFF encoding observed for all 58 IOBs and ON for P7 in TEST1; ON for the other groups is inferred by symmetry. R2's decoder used one polarity for all IOBs and disagrees with XACT here. |
| A11 | The peripheral-mode CCLK output pulses Low for three `clk` periods after each write, and the pulse of the final write completes after DONE. | S2 only says CCLK is "produced from the chip select and write strobe timing". |
| A12 | A line with no driver, and a sink whose multiplexer code selects no source, reads 1. | Undriven lines float on the device; XACT folds constants into tables and does not rely on them. |
| A13 | Repowering buffers do not split a segment: both halves carry the same net, and their direction bit is not modeled. | S2: buffers are bidirectional with direction set by the configuration; R3: never off, direction follows the driver (checked by R3 against XACT bitstreams). |
| A14 | The length-count match at LC starts the three-clock start-up sequence (LC+1/LC+2/LC+3) only once the interconnect labels have settled (section 9). | Model convention: the device routes instantly; in every test settling happens before LC, so start-up timing is unchanged. |
| A15 | Two drivers on one net: the lower label wins. | Contention is a design error; none occurs in the XACT bitstreams (R3 union-find, section 9). |
| A16 | Readback: the dummy clock is the first CCLK rising edge after the trigger, the dummy bits (driven 1) follow the second and third, frame bit 0 the fourth; each bit appears after the rising edge that clocks it. The storage-element and IOB-input states that the device returns at unused positions are not modeled: those positions return their stored value. | S5 gives the sequence but not the edge alignment or the positions of the state bits ("MAKEMASK" data, not available). |
| A17 | ACLK carries the amplifier output (the XTL1 level); before configuration completes and during power-down ACLK reads 1. | S2 does not state the polarity. |
| A18 | Interconnect delay: Elmore RC model of section 10 with parameters fitted to XACT's TEST1 net delays. | XACT's delay calculator is not documented; S2 describes the RC nature and the repowering buffers. |
| A19 | Reprogram-enable configuration option is not decoded; a confirmed High-to-Low transition on DONE/PROG always triggers reconfiguration. | S2 pp. 1-25..1-26 and Fig. 12 describe an optional reprogram-enable bit; R2 leaves four option bits unnamed (`Other UNknown 1..4`, bits 2, 30, 73, 638). Needs MAKEBITS captures with the option toggled to pin the bit. |
| A20 | Readback option bits (`Other Single/Unlimited...`, `Other FPGA readback Enabled/Disable`) are decoded as `(0,0)` on command, `(1,0)` once, `(1,1)` never, with `(0,1)` treated as on command. | Assumed from R2's bit-map labels and shared by `gen_cfg_map.py` and `xc2064_oracle.py`; all ten fetched XACT bitstreams hold `(0,0)`. Needs MAKEBITS captures for "once" and "never" to pin independently. |
| A21 | `PWRDWN` Low during configuration is ignored (`pd` is active only while operating). | S2 Fig. 12 shows power-down only from user operation; behavior during configuration is not specified. |

## 8. Unsupported and out of scope

- Interconnect elements without a configuration bit that R3 leaves out of the graph: six
  crossings with `col.A.io2` at P13-P23 (no PIP bit; MAKEBITS cannot program them either) and
  one K-multiplexer source each on the right and bottom edges (stubs of unknown origin).
- The reprogram-enable configuration option (S2 pp. 1-25..1-26; bit position not identified
  in R2, A19): reprogramming is always enabled.
- Readback of storage-element and IOB-input states (positions undocumented, A16).
- The oscillator's analog behaviour (start-up, amplitude, frequency range); the testbench
  closes the loop with an ideal delay line.
- Delays of CLBs, IOBs and the clock buffers in timing simulation (only the interconnect
  delays of section 10 are applied), speed-grade scaling, electrical levels, TTL/CMOS
  thresholds, battery back-up behaviour.
- No physical or silicon-equivalence claim is made from RTL tests.

## 9. Interconnect

### 9.1 Graph

`src/xc2064_graph.json` is the routing graph of R3 exported by `scripts/export_graph.py`:
663 routing nodes (pieces of line between break points), 4,176 connections and multiplexers
for all 442 sinks. Connection kinds:

| Kind | Count | Hardware |
|---|---|---|
| switch (Magic bit) | 2,520 | pass transistor between two segment ends of an 8-pin switch matrix |
| pip | 798 | crossing of two general lines |
| junction | 49 | connection point of the fifth vertical line |
| out | 448 | CLB X/Y onto a line (directed) |
| iobi | 353 | pad input onto a line (directed) |
| clkout | 8 | ACLK onto a vertical Long Line (directed) |
| CLB input mux | 2,064 sources | A, B, C, D, K of each CLB; direct connections from neighbouring X/Y and pads |
| IOB O / T mux | 410 / 232 sources | pad output data and three-state control |
| K mux | 22 sources | edge clocks of the latched IOB inputs |
| clock buffer mux | 12 sources | GCLK and ACLK inputs |

A connection is on when its bit is 0; a multiplexer selects source *s* when
sum(cfg[bits[n]] << n) equals the code of *s*.

### 9.2 Hardware model (`xc2064_route.sv`, generated by `scripts/gen_routing.py`)

Each routing node holds an 8-bit label: the identity of the driver it is connected to (CLB X
0-63, CLB Y 64-127, pad inputs 128-185, GCLK 186, ACLK 187, I/O clocks 188-191, none 255).
Every reference clock a node takes the minimum label reaching it through switched-on
connections (directed connections only in their direction). Labels restart from "none" while
the configuration memory is cleared. Clearing switches every connection off and loading
only writes each frame once, so connections only switch on during a load and labels converge
monotonically to the driver of each net; `settled` reports that no label changed. A sink reads
the value of the driver whose label its multiplexer selects (A12). GCLK, ACLK and the edge
clocks are evaluated in dependency order (ACLK, then GCLK, then the rest).

### 9.3 Evidence

- TEST1 (XACT 5.1): every routed XACT net's sinks resolve to its driver (49/49 checks); the
  nets CB and DB are not reached by XACT's own routing and are skipped.
- TEST1 and the nine R4 XACT bitstreams loaded through the pins: all 442 sink labels agree
  with an independent union-find over R3's switched-on connections; no net has two drivers.
- Pin-level designs placed and routed on the graph (`scripts/xc2064_designs.py`), simulated
  from the pins against behavioral models of the intended logic: combinational logic,
  a GCLK-clocked counter with RESET, an ACLK-clocked shift register over direct connections,
  a three-state output and a latched input on an edge clock.
- The IOB buffer-mode decode of section 6 (A10) agrees with R3's T-multiplexer codes for all
  58 IOBs.

## 10. Interconnect delay (`scripts/xc2064_timing.py`)

### 10.1 Model

The data book describes the interconnect as metal segments joined by pass transistors, i.e.
RC networks, with bidirectional repowering buffers at the boundaries of nine sections (S2
"Interconnect"). The model takes the routed tree of each driver (the switched-on connections
of the configuration) and computes Elmore delays:

- each connection is a resistance: R_out (CLB X/Y onto a line), R_pad (pad input onto a line),
  R_sw (switch matrix, PIP, junction);
- each node is a capacitance: C_local (single-length segment, the unit), C_fifth = C_local,
  C_long (Long Line), plus C_load for every multiplexer input that selects it;
- a repowering buffer on a section-boundary piece (pieces `@C`/`@F` of the single-length
  lines) splits it: the near half loads the stage before, the buffer adds T_buf, and R_buf
  (= R_out) drives the rest as a new stage;
- a sink's delay is the arrival time at its selected node plus T_mux.

### 10.2 Calibration

The free parameters are fitted (Nelder-Mead on log-parameters) to the 75 usable net delays
that XACT 5.1 reports in TEST1.LCA ("Netdelay", header "Speed -10"; one value of -2.0 ns is
skipped). Pad T pins whose buffer is always on or off are placed at the T source XACT names.

| Parameter | Value |
|---|---|
| R_sw x C_local | 0.402 ns |
| R_out x C_local (= R_buf) | 0.185 ns |
| R_pad x C_local | 1.011 ns |
| C_long / C_local | 8.88 |
| C_load / C_local | 0.352 |
| T_buf | 3.91 ns |
| T_mux | 0.495 ns |

Fit: RMS 1.73 ns, mean |error| 1.21 ns, max 5.54 ns over 1.5-44.4 ns. Leave-one-net-out
cross-validation: RMS 3.42 ns, max 7.13 ns. The values are of the same order as prjfreeman's
independent estimates (about 0.5 ns per single-length segment behind a switch, 4 ns per Long
Line and per buffer at -70). The speed grade that XACT's "Speed -10" denotes is not known.

### 10.3 Timing simulation

With `XC2064_TIMING` defined, every interconnect sink of `xc2064_route` follows its zero-delay
value after `sink_dly_ps[k]` (transport delay); the testbench loads the delays that
`xc2064_timing.py report` computes for the loaded configuration. CLBs, IOBs and the clock
buffers stay zero-delay.

