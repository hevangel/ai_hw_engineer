# Specification: Intel iAPX 43205 (Memory Control Unit)

**Status: every function except the points listed in the
[report](../report/final_report.md) exists in RTL, with a top level that has the documented pads.** The target is architectural behaviour: registers, bus messages, error
correction, refresh and recovery. Storage array cycle timing is not documented in
the available manuals and is out of scope.

A Memory Control Unit (MCU) joins one storage array to the memory bus (MACD). It
corrects single-bit errors, refreshes and scrubs the array, holds the
read-modify-write lock, and can move to a second bus if its own fails. It never
sends requests.

Sources, tags (ICA, DS, P307, P494) and the rules shared with the BIU are in the
[43204 specification](../../intel_43204/spec/spec.md): bus messages (section 3),
error reports and recovery (6), and bus switching (7). ICA page numbers have no
tag.

| File | Contents |
| --- | --- |
| [`mcu_registers.tsv`](mcu_registers.tsv) | 70 register fields with INIT value, access and page |
| [`mcu_init.tsv`](mcu_init.tsv) | INIT parameters |
| [`mcu_pins.tsv`](mcu_pins.tsv) | 68 pads |
| [`mcu_ecc.tsv`](mcu_ecc.tsv) | ECC syndromes |
| [`mcu_slad_map.tsv`](mcu_slad_map.tsv) | Address bits on the storage bus, by RAM type |

`python3 ../intel_43204/scripts/check_interconnect_tables.py` checks them.

## 1. Memory accesses

- The MCU answers when address bits 23:16 on the memory bus lie between Memory
  Start and Memory End [C-18]. This address has already been reordered by the
  BIU. The MCU must also have Memory Enabled = 1 and a bus state other than
  0000. INIT clears Memory Enabled.
- An array word has 32 data bits, 7 check bits and a spare bit. The array address
  has 20 bits, so an MCU covers up to 4 Mbytes.
- P307 says the MCU subtracts the start address, so that an array always begins
  at 0. ICA does not say (K5).
- **Read.** Data normally goes out before it has been checked. The BIU holds it
  until an error report could have arrived [5-11]. With *staging* the MCU checks
  and corrects first. Staging applies in the permanent error window, and always
  when State bit 9 is 1. With bit 9 set, correctable errors are not reported
  [10-4].
- **Write.** Every write is a read, check, merge, write sequence. The check
  proves that the RAMs hold the right address before anything is changed [5-10].
- **Force Bad ECC.** Writes the complement of the correct check bits to every
  word that contains an addressed byte [9-4, P307] and sets the FBE flag. Later
  reads give syndrome 7F, an uncorrectable error. The same request may come again
  after an error report; it is then accepted (K58).
- **RMW lock.** Held in the MCU, with no timeout [5-10]. It moves with the MCU
  when the bus switches [6-12].

## 2. Error correction

The code covers the 32 data bits and the 20 array address bits [5-10].

- `mcu_ecc.tsv` gives the syndrome for each single wrong bit. That is also the
  column of the check matrix for that bit, so check bit *i* is the parity of all
  data and address bits whose syndrome has bit *i* set.
- All 59 columns are distinct and have odd weight. Any two wrong bits therefore
  give a nonzero, even-weight syndrome, which is never mistaken for a single
  error.
- Whether each check bit is stored true or inverted is not documented (K3).

| Syndrome | Meaning | Report |
| --- | --- | --- |
| 00 | no error | |
| listed D or E bit | correctable | Correctable ECC |
| listed A bit | wrong address | Uncorrectable ECC; no write is done while Diagnostic bit 9 is 1 [C-16] |
| 7F | forced bad | Uncorrectable ECC |
| any other | several bits | Uncorrectable ECC |

An uncorrectable error found by the *passive* MCU of a married pair, after the
active one has replied, is reported as Unsafe Module, because no retry will
follow [5-11].

Diagnostic bits change this [C-16, 10-2]:

| Bit | Name | Effect when 1 |
| --- | --- | --- |
| 4 | disable scrub report and log | Errors found by scrubbing are neither logged nor reported |
| 5 | disable ECC error reporting | Logged but not reported |
| 8 | disable ECC correction | Data is not corrected, for reads or the read part of a write |
| 9 | enable scrubbing | Refresh corrects errors. Also, an uncorrectable error stops the write part; when 0, the write goes ahead |

### 2.1 Array error log

Registers 0D and 0E keep the first error: address, syndrome and flags. Later
errors only set "additional unlogged error". Software clears the flags by
writing 0. Scrub errors are logged and reported only when the log is empty [7-15].

### 2.2 Spare bit

Spare Bit Select 0 to 31 replaces that data bit with the spare RAM, and 32 to 38
replaces check bit 0 to 6. Any other value, including the INIT value 63, disables
it [C-19, 6-8]. After a switch, scrubbing corrects the spare bit word by word and
reports a burst of single-bit errors.

Chip order is spare 0, data 1 to 32, check bits 33 to 39 [C-19].

## 3. Refresh and scrubbing

- The interval decrementer counts clocks. At zero it reloads from Refresh Interval
  and requests a refresh. The INIT value 77 gives 128 cycles in 1.9712 ms at
  5 MHz [C-25].
- The 20-bit refresh address counts down. On reaching zero it reloads with Array
  Address Size in the top 6 bits and ones below, so `size + 1` regions of 16K
  words are covered [C-27].
- Each refresh also reads one word and checks it; with scrubbing enabled it
  writes back a corrected word.
- Diagnostic bit 10 stops refresh requests, but the decrementer still counts.
  Bit 11 requests refresh continuously, at lower priority than accesses [10-2].
- Order of service: timed refresh, then accesses, then continuous refresh [C-16].
- Every location is checked "approximately once a second" [8-10]. No array size or
  clock is given, but 256 Kbytes at 5 MHz fit: 65536 words at 77 clocks are
  1.009 s.
- Clear Memory takes about 40 ms for 256 Kbytes [6-9], or 610 ns a word: 3 clocks at 5 MHz,
  5 at 8 MHz.
- The decrementer holds its value during INIT. **Clear Memory must be issued
  after a cold start** to load it [C-26].

## 4. Storage bus

SLAD19:0 carries the array address in one cycle, then data in two.

- `mcu_slad_map.tsv` places address bits by RAM type (Device Type bits 15:14).
  Type 11 is undefined.
- **Partial RAMs.** Chips with one bad quarter are usable. The two address bits
  that select a quarter (15:14 for 64K RAMs, 17:16 for 256K) become
  `bits XOR NOT type`, where type is Device Type bits 13:12. The bad quarter
  then lies at the top (11), and Memory End is set below it. Type 11 changes
  nothing: a good RAM [C-8].
- Which half is transferred first is given only by P307: 20 data bits, then 12
  data bits with the check and spare bits (K6).
- The array orders a word with the spare bit lowest, then data, then check bits
  [6-7, 6-8]. Together with P307 this puts the check bits on SLAD19:13, D11:0
  on SLAD12:1 and the spare on SLAD0 in the second cycle (K28).
- Signals: RAS/ starts a cycle, WE/ writes, DEIN/ says SLAD is ready for array
  data, and REFRESH marks a refresh cycle [DS p.18, 19].
- Device Type bit 8 chooses nominal (1) or one clock longer (0) access. Bit 7
  selects Ripplemode reads. Bit 9 checks for row crossings and must be 1 when
  bit 7 is 0 [C-8].

## 5. Two buses

An MCU is wired to a normal and a back-up bus, whose IDs differ in the middle bit.
BUSSEL selects one from bus ID bit 1 and the bus state [C-10]; its polarity is not
given. Switching follows section 7 of the 43204 specification with SPARE = 0.

- State bit 8 (four-way) must match the BIUs' interleave setting.
- The bus state bits can be written only while Diagnostic bit 12 is 1.
- The Toggle command (17) inverts the middle bit of the bus ID. It assigns modules
  to buses at start-up and leaves the bus state alone [6-18].
- Bus ID always names the normal bus, even while the back-up is in use [C-10].

## 6. Shadowing

Two MCUs with identical arrays can be married. Differences from BIUs [6-8 to 6-11]:

- They stay in step by message, not by clock, since refresh and corrections
  differ. The active role swaps after each reply.
- The passive MCU can be at most one access behind, so the input queue holds
  **four** requests although the bus allows three. If an error report arrives
  while it is behind, it first finishes that access.
- Register accesses are not shadowed: each MCU answers to its own module ID.
- There is no logical ID.

Set-up: stop accesses; make the arrays identical (Clear Memory or copying); set
Shadow in one; give both the same address range; set Married in the primary, then
in the shadow. The manual's list leaves out Spouse ID, but C-11 requires it before
Married is set.

After a permanent failure of its module, an MCU clears Memory Enabled, stays on
its bus and still answers register accesses [8-7].

## 7. Commands

Accesses use the address in registers 0C and 0B.

| Register | Access | Effect |
| --- | --- | --- |
| 14, 15 Access Data | read | Low or high half of the word, uncorrected; errors are still logged and reported |
| | write | Correct the other half, then write the word with new check bits |
| 16 Access ECC Bits | read | The 7 check bits, unchecked |
| | write | Correct the data, then write it with the given check bits |
| 17 Toggle | write | Section 5; reports Toggle |
| 18 Clear Memory | write | Load both refresh counters and zero the array. Requests queue meanwhile |
| 19 Clear Location | write | Zero one word with correct check bits; acknowledged when done |
| 1B Test Detection | read | Reads the addressed word, inverts every detector and returns the low half. Reports No Error if all trip, else Module |
| 1C Test Report | write | Data bit 0: 0 checker, 1 master (K7) |
| 1D, 1E, 1F | write | Interchange, Detach, Attach: as on the BIU |

Commands that send a report, and Clear Memory, are acknowledged before they run
[10-6, 10-8]. Accesses queued behind a long Clear Memory can time out.

## 8. INIT

`mcu_init.tsv` lists the pins. SLAD is sampled in two phases, D1 and D2.
BCHKIN/M chooses master (1) or checker (0) [5-11, DS]. INIT/ lasts 40 to 100
clocks [DS]. Parity errors lock the node in INIT as on the BIU.

A **warm start** (MACD11 = 1) keeps both refresh decrementers, Spare Bit Select
and the array error log [C-14]. The array itself should then survive, though the
manual does not say so.

### 8.1 Pin timing

Read from the waveform drawings in DS pp.27 to 30. CLKB lags CLKA by a quarter
period. The drawings give the edge; this project does not model delays.

| Pins | Sampled | Change after |
| --- | --- | --- |
| MACD, CTL, CHK | CLKA rise | CLKB rise, also when they are released |
| MBOUT | CLKA rise | CLKA rise |
| RQ/, CONT/ | CLKA fall | - |
| BERL1/, BERL2/, BCHKIN/M, ABCHK, INIT/ | CLKA rise | - |
| BERLOUT/, BUSSEL | - | CLKA rise |
| BCHK | - | CLKB rise |
| SLAD | CLKA fall | CLKA fall |
| RAS/, WE/, DEIN/, REFRESH | - | CLKA fall |

Master and checker share every pin that the checker compares [5-6]. The checker reads
RAS/, WE/, DEIN/, REFRESH and MBOUT and leaves them undriven.

## 9. Error causes

| Detected | Report |
| --- | --- |
| Mismatch on SLAD, RAS/, WE/, DEIN/, REFRESH | Unsafe Module |
| Mismatch on MACD, CTL, CHK; buffer check | Module |
| Mismatch on MBOUT; BERL parity or sequence | Bus/Module-High |
| MACD parity | Bus/Module-Low |
| Any, after the module has failed | Bus/Module-Low |

An MCU reports bus faults as bus *and* module, since it could otherwise carry its
own fault to the other bus. A BIU's plain Bus report outranks it if the bus itself
is at fault [5-17, 7-11].

## 10. Assumption and discrepancy ledger

Ledger J in the 43204 specification covers shared items. "Adopted" and the
`ASSUMPTION:` rule are as there.

| ID | Issue | Adopted |
| --- | --- | --- |
| K1 | Array size pins at D1: C-27 says SLAD15:10; D-4 says 14:9 | 14:9. SLAD15 is the buffer check enable on p.5-11, which agrees with D-4 |
| K2 | Bus state is loaded from SLAD12 on C-13, but the redundant bus bit is SLAD16 on D-4 | SLAD16. SLAD12 lies inside the array size field |
| K3 | Check bit polarity, and so the check bits stored for zero data at address 0, are not given | None. RTL needs a parameter. Reports and corrections do not depend on it; Access ECC Bits does |
| K4 | C-8 and C-9 number "memory bus address" bits 19 to 0. Taken as byte addresses, the byte select would go to the RAMs and a quarter of a 64K RAM would not be bits 15:14 | They number 4-byte words, so bit *n* is byte address bit *n* + 2 |
| K5 | Subtracting Memory Start is only in P307. ICA and DS do not describe it, and C-8's remapping needs addresses that start at 0 | Subtract. To be confirmed: with arrays aligned to their size there is no difference |
| K6 | Order of the two SLAD data cycles is only in P307 | High half first |
| K7 | Test Report data bit 0: C-36 says 0 = master; 7-19 and 10-7 say 0 = checker, for both chips | 0 = checker |
| K8 | Toggle reports "toggle error" on C-32, but No Error on 10-8 | Toggle, type 0: Tables 7-1 and C-2 agree |
| K9 | C-34 names the address registers 0B and 0A; they are 0C and 0B. C-14 points to Appendix E for bus switching; it is F. C-8 writes "c" for the array speed bit "s" | Corrected |
| K10 | Lock size, reply latency and the SLAD cycle sequence are not given | One lock per MCU (43204 J7). Storage timing and reply latency are assumptions (K26, K37), so the model is not cycle-exact. Refresh priority is on C-16 |
| K11 | DS calls a buffer check failure both a "bus error" and a "module error" on p.17 | Module [5-9] |
| K12 | Error Log High address: text says cleared by cold INIT, the figure shows no INIT value | Cleared |
| K13 | The address bits A19 to A0 in Table 7-3 are not tied to a point in the address path | The storage array address after partial-RAM remapping and before the SLAD reordering. Another choice changes stored check bits, not detection |
| K14 | Partial RAM types are described for 64K and 256K RAMs only | No remapping for 16K RAMs or the undefined RAM type 11 |
| K15 | Error report log, permanent bit: C-4 says Interchange clears it; 7-14, 10-3 and 10-7 say it sets it. 7-13 says it stays set if any of several reports was permanent, but also that only the count survives a new report | Set by Interchange. Sticky until the count returns to zero, so the first error after an Interchange shows its own value |
| K16 | Software and hardware changing one register in the same clock is not described | State: hardware wins. Array error log: the write first, then the new error. Refresh decrementers: the write wins |
| K17 | Device version value (Device Type bits 5:4) is not given | Parameter, default 00 |
| K18 | When MACD is sampled relative to the D1 and D2 phases is not given | With D1 |
| K19 | A scrub error while the array error log is in use: 7-15 says it is not logged; 7-16 and C-24 say any later error sets the overflow flag | It sets only the overflow flag, unless Diagnostic bit 4 is 1 |
| K20 | An interval of 0 is not described. At 77 the period must be 77 clocks (C-25), so the timer reloads instead of showing 0 | 0 acts as 256 |
| K21 | C-27 reloads the refresh address "when the count reaches zero", yet says `size + 1` full regions are covered | Address 0 is used, then the reload follows |
| K22 | Refresh requests that pile up are not described | One is remembered. None is lost if a request starts within 40 clocks and a cycle ends within 30 |
| K23 | With scrubbing disabled: 10-2 says bit 9 enables the *correction* during refresh; 5-10 describes checking and correcting on every refresh. Whether Disable ECC Correction affects scrubbing is not said | Every refresh checks its word and logs errors. Bit 9 only allows the write back. Bit 8 applies to accesses only |
| K24 | Whether refresh goes on during Clear Memory is not said. The sweep uses the refresh address counter | No separate refresh. The sweep reaches every row in time, but its cycles must refresh all banks, as REFRESH does for a refresh cycle |
| K25 | Whether the refresh address passes through the partial RAM remapping is not said | It does, or the scrub would read the bad quarter |
| K26 | Length of the storage cycle: address-to-data time, time between check and write, and precharge | Parameters. Default: data 3 clocks after the address (4 with Device Type bit 8 = 0), write two clocks after the check, 2 clocks precharge. An access takes 8 clocks if it only reads and 10 if it writes, one more with bit 8 = 0. Clear Memory takes 5 clocks a word, 41 ms for 256 Kbytes at 8 MHz |
| K27 | Whether the chip replaced by the spare is still written, and what an unused spare holds | It is written. An unused spare is written with 0 |
| K28 | Bit order in the second SLAD cycle. P307 names the contents, 6-7 the order within the array | Check bits, D11:0, spare, from SLAD19 down: the only order that fits both |
| K29 | A write to Access ECC Bits that does not enable the low byte | The word is read, corrected and written with correct check bits |
| K30 | Whether the array address registers (0B, 0C) and the error log address (0E, 0D) are before or after partial RAM remapping. 7-15 calls the logged address array-relative with the first location zero | Before. Software sees one gap-free range from 0; the bad quarter is hidden |
| K31 | Whether Test Detection returns corrected data [5-12] | Uncorrected, like Access Data Low |
| K32 | P307 aborts a write after any read error. C-16 and 10-2 say an uncorrectable error stops it only while Diagnostic bit 9 is 1 | C-16 and 10-2. With bit 9 at 0 a wrong address is written |
| K33 | What the unused byte of an odd-length reply carries, and which half of the bus a single register byte uses | Ones, as on an idle bus. MACD7:0, by the packing rule (43204 J10) |
| K34 | Whether reserved address bits 20:15 of a register access are checked, and which bus ID a node answers to on its back-up bus | Ignored. The Bus ID register, which always names the normal bus [C-10] |
| K35 | What happens if a request finds the queue of four full. This needs earlier requests to have timed out | It gets no reply and times out |
| K36 | When the timeout decrementer starts | Again for each request that becomes the oldest waiting one. The value 0 gives 128 clocks |
| K37 | When a reply may start. P307 only names about four message lengths as time available | After the last word has been read. On an idle bus a 4-byte read is answered 13 clocks after the request ends, a 16-byte read after 37. Without staging the data still goes out uncorrected |
| K38 | What a read-modify-write lock does if the read's reply times out | It is released, since the write that would release it will not come. ICA has no timeout on locks and does not mention this case [5-10] |
| K39 | What a failed copy of an error report line does. 7-1 only says the lines are duplicated | It is ignored while the other copy carries a good message. A line stuck at one level is never a message |
| K40 | How a married pair keeps its turns when the active MCU's reply times out | The turn passes on, as after a reply |
| K41 | When BCHKIN/M is sampled as the role | At the end of INIT |
| K42 | Which component reports a comparison error | Only the checker. A master would compare its own pins with themselves |
| K43 | Delay of the BCHK loop through the bus buffers | None: it returns within the clock |
| K44 | Whether Test Detection needs the buffer check when INIT left it disabled | No, or a board without its logic could never pass |
| K45 | Order of error types: Table 7-1 and the text on 5-15 differ | Table 7-1: the higher code wins, as on the line |
| K46 | What a module does after both it and its bus have failed | It stays mute until INIT and logs its own errors |
| K47 | Which bus ID a report from the back-up bus carries, since Bus ID always names the normal bus [C-10] | The bus in use: the field is the physical location [7-5] |
| K48 | What an MCU does if both copies of the last report message are bad. 7-9 describes BIUs | No Error from its own node, so that it stays in step. If the sequence bit itself is wrong on a bus without a first message, the node takes it for a first message and waits for the next one; no timeout is documented |
| K49 | What Disable Recovery (Diagnostic bit 1) leaves in force | Interchange only [C-15]. Logging goes on |
| K50 | Whether a failed module still follows bus switching. 8-7 says it stays on its bus, and 5-16 that it must not reach the other | Its bus state no longer changes |
| K51 | BUSSEL polarity | 0 selects the bus whose ID has middle bit 0 |
| K52 | Refresh Interval Decrementer after a cold start: C-26 says it keeps its value and must be loaded by Clear Memory before FRC works; C-14 says a cold INIT changes it | It loads 77. Otherwise a checker refreshes at another time than its master and reports the module before software can act |
| K53 | When a sender gives way if the two copies of the line differ | Only when both copies in the message read 1, so noise on one cannot silence everyone. If one copy dies while *different* reports compete, that message can be lost to bad parity |
| K54 | How the board tells the parameter phases D1 and D2 apart | The MCU reads them like a word from the array: DEIN/ low for two clocks, D1 first, every 16 clocks during INIT |
| K55 | When the array puts data on SLAD after DEIN/ | First half after the first CLKA rise with DEIN/ low, second half one clock later |
| K56 | The array buffer check. ABCHK is the OR of the CAS and WE/ signals to the array [5-6], but the level and clock at which the MCU expects it are not given | ABCHK is an input without a function |
| K57 | An error whose report starts inside the permanent error window but ends after it | It is a new, transient error: 43204 ledger, J24. The window runs on while the report comes in, and a report whose last bit falls in its last clock still counts |
| K58 | A BIU repeats every unfinished access after an error report, Force Bad ECC included [8-4]. The first try may already have marked the word, and the check before the write then finds an uncorrectable error. The manuals do not mention this case | A Force Bad ECC request that finds syndrome 7F writes the mark again and reports nothing. Any other uncorrectable error is reported as usual, so an address failure is still caught. Without this rule the joint test with the 43204 loses a healthy memory module after a processor module fails |
