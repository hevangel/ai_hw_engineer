# Test plan

## Scope

The base SIM8-01 board model and its original Intel firmware, verified by
simulation against the documented behavior in the MCS-8 manuals (Rev 2
and Rev 4). Paper tape load path is exercised over the modeled ASR-33
serial link at 110 baud.

## Testbenches

### tb_panel
- Reset leaves CPU in STOPPED (`halted=1`, no bus activity).
- Interrupt jam RST (opcode 0x05) from the interrupt input port executes
  the restart; jam NOP starts the monitor.
- READY active-low holds the machine in WAIT; single-step retires one
  instruction at a time.
- Memory POKE while parked is safe (no in-flight cycle).

### tb_monitor
- Loads `monitor_a0862.hex` into ROM 0-2.
- Boots (RST jam -> NOP jam) and waits for the first monitor prompt on
  the TTY.
- Feeds the paper tape image for A0802 (RAM test) in the monitor's
  octal format; verifies the RAM test runs and terminates at its
  documented "DONE" state (all output latches steady, no error code
  painted on output ports).
- Same for A0801 (output test pattern walk) and A0800 (TTY control
  echo of a transmitted character).
- Checks memory contents of loaded RAM bank against the assembled image.

### tb_tty
- Serial line timing: transmit frame has 1 start bit (space), 8 data
  bits LSB first, stop/ idle (mark); bit period 9.09 ms at 500 kHz
  (4545.45 clocks).
- Start-character interrupt: in STOPPED, a falling edge on the receive
  line raises INTERRUPT (jumper B path); the CPU starts and reads the
  character.

### tb_sim8_path
- The 3205/3404-based address latch path produces the same mem_addr /
  cycle code as the behavioral latch model (native SIM8-path check in
  the 8008 design).

## Real-software regression

`run_all.sh` runs the original Intel example programs (A0800, A0801,
A0802) and the control PROM monitor A0860-A0862 on the RTL model. The
programs are derived from Intel's own listings (independent of this
repo's RTL), satisfying the independent-oracle rule for software.

## Reporting

Record in `report/final_report.md`: exact commands, log evidence,
memory/register dumps, timing measurements and known limits.
