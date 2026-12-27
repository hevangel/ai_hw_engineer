"""Reference model of the operators on the process that use no port. A part of gdp_core.Core.

Written from 171860-004 pp.9-40 to 9-42, 10-100, 10-101 and 12-34 without the RTL or the
microprogram. Rules that the manual leaves open have B numbers of the 43202 ledger.
"""
import gdp_address as adr

PROCESS, SET_MODE = 5, 1 << 1                          # system type and type right [p.9-11]
RIGHTS_FAULT, MISMATCH = 0x0206, 0x0208                # [p.12-34]
INDICES = 0xFFF0FFF0
CLOCK = 22                                             # process object, data part [p.9-42]
KEPT = 0x43                                            # Unbound, Process Faulted, Trace Enable [p.10-100]
NAMES = {"SET_PRCS_MODE", "READ_PRCS_CLOCK"}


class Process:
    def op_set_prcs_mode(self, selector, value):
        """The access descriptor must name the current process (B66)."""
        unit = self.unit
        ad = unit.select(selector)
        if not ad & 1:
            raise adr.Fault(adr.AD_INVALID, selector)
        if not ad & SET_MODE:
            raise adr.Fault(RIGHTS_FAULT, selector)
        self.qualify(8, ad, PROCESS)                   # refinements of processes are not supported (B63)
        carrier = unit.part(5, "AP", 0, 4, False)      # the current process carrier of the processor ...
        unit.resolve(9, carrier)
        current = unit.part(9, "AP", 7, 4, False)      # ... carries the current process
        if (ad ^ current) & INDICES:
            raise adr.Fault(MISMATCH, selector)
        self.set_status(self.process_status & KEPT | value & ~KEPT & 0xFFFF)

    def op_read_prcs_clock(self):
        """Without the timers of stage 10 no time is used in the service period (B67)."""
        return self.unit.part(4, "DP", CLOCK, 4, False)
