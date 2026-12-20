# Am9513 and Am9513A functional specification

- [AMD 1980 MOS/LSI Data Book, Am9513, pp. 7-110 onward](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1980_AMD_MOS_LSI_Data_Book.pdf#page=329).
- [AMD 1980 Peripheral Products Interface Guide, Am9513, pp. 4-47 onward](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1980_AMD_Am9500_Peripheral_Products_Interface_Guide.pdf).
- [AMD 1987 MOS Microprocessors and Peripherals Data Book, Am9513A, pp. 2-30 onward](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1987_AMD_MOS_Microprocessors_and_Peripherals_Data_Book.pdf#page=46).

## Interface and revisions

There are five counters. `REV_A=0` selects Am9513 and `REV_A=1` selects
Am9513A. The A revision adds Mode X (1987 Fig. 1-15); the other documented
operating modes and host encodings are shared. This is a digital model of
the sampled interface. `clk` samples the host bus, five `src` and `gate`
pins and oscillator input `f1`. An output value and drive enable represent
each OUT pin. The data bus has separate input, output and per-byte drive
enables, with bit 0 for DB0–7. DB8–12 of `db_i` serve as auxiliary gates in
8-bit mode and are electrically independent of the lower byte.

## Host interface

The selected command port writes the low byte, and reads live status. A
selected data read gives the prefetched register value, held for the read
strobe. In 8-bit mode the low byte is first and DB8–15 are undriven. Status
reports the low-byte-next flag in bit 0 and internal post-polarity OUT1–5 in
bits 1–5, even when the physical OUT driver is off. Status through the data
port returns its prefetched value in either byte position. The flag is set
when a pointer command succeeds and held set in 16-bit mode. In 8-bit mode
it toggles for every data access, including with MM14 set. A full 16-bit
command has FFh in the high byte (1980 Fig. 9 and command initiation).

The pointer command is `000 EE GGG`. Groups 1–5 select a counter, with
element 0 = Mode, 1 = Load, 2 or 3 = Hold. Group 7 selects Alarm 1, Alarm 2,
Master Mode or Status in element order. Groups 0 and 6 are illegal. With
MM14 clear, a completed word advances through Mode → Load → Hold → next
counter's Mode, Hold → next Hold (element 3), or Alarm 1 → Alarm 2 →
Master Mode → Alarm 1. Status stays selected. Selecting a pointer or
completing a data access refills the prefetch. A command other than pointer
load can disturb prefetch on the part; software should reselect the pointer
before the next data read, including after a hardware save.

| Command | Effect |
| --- | --- |
| 20h/40h/60h + mask | Arm / Load / Load then arm |
| 80h/A0h/C0h + mask | Disarm and save / Save / Disarm |
| E1h–E5h / E9h–EDh | Clear / set the addressed output toggle |
| F1h–F5h | Step the addressed counter, regardless of arm or gating |
| E0h / E8h | Clear / set MM14 |
| E6h / EEh | Clear / set MM12 |
| E7h / EFh | Clear / set MM13 |
| FFh | Master reset |

Mask bit 0 selects counter 1. FFh disarms all counters, sets Mode to 0B00h
and clears Master Mode, Load and Hold. It preserves counter contents and
the data pointer. AMD documents Load All (5Fh) and a legal pointer command
after reset (1980 pp. 7-129, 7-134).

## Counter datapath

Mode fields are output CM2:0, up CM3, BCD CM4, repetition CM5, reload CM6,
special gate CM7, source CM11:8, falling edge CM12 and gate CM15:13. The
source list is previous counter TC, SRC1–5, GATE1–5 and F1–5. The gate list
is none, previous TC, next gate, previous gate, own high, own low, own
rising, own falling. In 8-bit mode the counter's auxiliary gate qualifies
the selected gate before polarity selection. The gate pins used as count
sources remain raw (1987 Fig. 1-13 and 1-17).

| Modes | Behavior |
| --- | --- |
| A/B/C | One TC then disarm. Software / level / edge start. |
| D/E/F | Repeat. Software / level / edge start. F waits for a new trigger after each TC. |
| G/H/I | Alternate Hold then Load on TC after Arm, then disarm after two TCs. Software / level / edge start. |
| J/K/L | Repeat alternating Hold and Load. Software / level / edge start. L waits for a new trigger after the second TC. |
| N/O | Level / edge one shot with gate save and retrigger on the first qualified source edge after the gate edge. |
| Q/R | Level / edge repeat with gate save and retrigger. R waits for a new trigger after each TC. |
| S/V | Raw own gate selects Load when low and Hold when high. S disarms after two TCs and V repeats. |
| X (A only) | Edge start, save on subsequent gate edges while counting, reload from Load and wait for a fresh gate after TC. |

In down count, TC occurs on the accepted edge from 0001h. In up count it
occurs from FFFFh or 9999 BCD. Reload is on that edge and TC remains active
until the next selected source edge, which still counts if gated off or
disarmed. A pending disarm takes effect on exit from TC. LOAD while armed
and committed to TC acts as the next count; LOAD during TC ends it, or
re-enters it if the reloaded value commits the next count. Save preserves
the pre-edge count on a simultaneous sampled count. OUT codes 000 and 100
hold low or are high impedance, respectively. Status observes active-high
TC in 000 and active-low TC in 100. Codes 001/101 give active-high/low TC.
Code 010 gives TC toggle. The Alarm 1/2 comparators override the live output
in supported driven modes and follow the output polarity. In TOD with both
enables set, comparator 2 requires both matches.

## Master mode

MM1:0 select ordinary counting or TOD (divisors 5, 6 or 10). In TOD, BCD
counter 1 stores seconds, tenths and a fractional digit. Counter 2 stores
hours and minutes. Software connects counter 2 to counter 1 TC using the
source selector. The 24-hour rollover limits are 59.9 plus the fractional
digit and 23:59, respectively (1980 Fig. 14). MM2/3 enable the comparators.
MM7:4 select the FOUT source (0 or 11 = F1, 1–5 = SRC, 6–10 = GATE, 12–15 =
F2–F5). MM11:8 set divide by 1–15 or 16 for zero. MM12 forces FOUT low.
MM13 selects bus width, MM14 disables pointer advance and MM15 selects
binary (/16 per tap) or decimal (/10 per tap) scaling. F1 is the oscillator
input, and each further tap divides the previous one.

## Assumption ledger and limits

- Selected RD/WR strobes need at least one sample and separate accesses
  need an inactive sample. Write acceptance uses the first selected
  sample. Source signals need one sample at each level. The model has no
  analog oscillator, CDC synchronizers, recovery nanoseconds, electrical
  timing grades or physical pin buffers. Cascading between counters is
  sampled rather than an asynchronous ripple path.
- Hardware `rst_n` seeds undefined power-up state (including counters,
  alarm registers, pointer and clock phase) for deterministic simulation.
  FFh preserves alarm registers, the pointer address and counters. It
  clears the output toggle. TC may remain active until Load or a source edge. FFh preserves the programmed byte position.
- Reserved commands and illegal pointer groups do nothing. Reserved modes
  M/P/T/U/W and Mode X on Am9513 do not count from a hardware source.
  Reserved OUT codes are driven low. Invalid BCD digits are outside scope.
- A stable prefetch is retained across non-pointer commands and hardware
  saves. AMD requires software to refresh it before relying on its value.
  Undefined high bits of status are modeled as zero.
- For odd FOUT divisors the high interval rounds up to a whole source
  period. Divider phase resets when gated off or reprogrammed. The scaler
  restarts if its radix changes. AMD allows transients during reprogramming.
- If bus, gate and source events land on the same sample, reset and
  selected arming/loading/disarming operations take precedence over
  ordinary counts. STEP takes precedence over a pending gate reload. Software SAVE and gate capture sample the old count.
  A simultaneous first triggering gate edge and count edge begins counting
  with the following source edge. Program routing while disarmed and
  stable to avoid mux transitions being seen as source or gate edges.
