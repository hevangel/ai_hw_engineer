"""Reference model of the operators on the process and processors that use no port. A part of gdp_core.Core.

Written from 171860-004 pp.9-31 to 9-34, 9-40 to 9-42, 10-100 to 10-103 and 12-34 without the RTL or the
microprogram. Rules that the manual leaves open have B numbers of the 43202 ledger.
"""
import gdp_address as adr

PROCESS, SET_MODE = 5, 1 << 1                          # system type and type right [p.9-11]
RIGHTS_FAULT, MISMATCH = 0x0206, 0x0208                # [p.12-34]
INDICES = 0xFFF0FFF0
CLOCK = 22                                             # process object, data part [p.9-42]
PCO, SEND_IPC, MESSAGE_REGISTER = 16, 1 << 1, 2          # system type, type right [p.9-34], interconnect address
KEPT = 0x43                                            # Unbound, Process Faulted, Trace Enable [p.10-100]
NAMES = {"SET_PRCS_MODE", "READ_PRCS_CLOCK", "SEND_PSOR", "READ_PSOR_STATUS"}
RETRIES = 32                                           # of Object Locking [p.10-63]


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
        """The process clock and the time used in the current service period [p.10-101]."""
        return self.unit.part(4, "DP", CLOCK, 4, False) + self.used & 0xFFFFFFFF

    def op_send_psor(self, selector, code):
        """SEND TO PROCESSOR [p.10-102]. Returns the boolean. The PCO is unlocked before the result is
        stored (43202 ledger B79)."""
        unit = self.unit
        ad = unit.select(selector)
        if not ad & 1:
            raise adr.Fault(adr.AD_INVALID, selector)
        if not ad & SEND_IPC:
            raise adr.Fault(RIGHTS_FAULT, selector)
        self.qualify(8, ad, PCO)
        word = unit.part(5, "DP", 2, 2, False) & 0xFF00 | 1
        for _ in range(RETRIES + 1):
            old = unit.part(8, "DP", 0, 2, False, half=1)
            free = not old & 3
            unit.part(8, "DP", 0, 2, True, word if free else old, half=2)
            if free:
                break
        else:
            self.events.add("IPC refused: locked")
            return 0
        sent = not unit.part(8, "DP", 4, 2, False)     # nobody has still to answer
        if sent:
            unit.part(8, "DP", 4, 2, True, unit.part(8, "DP", 6, 2, False))
            unit.part(8, "DP", 2, 2, True, code)
            unit.access(adr.WRITE, MESSAGE_REGISTER, 2, unit.part(8, "DP", 8, 2, False), space=1)
            self.events.add("IPC sent")
        else:
            self.events.add("IPC refused: busy")
        unit.part(8, "DP", 0, 2, True, 0)
        return int(sent)

    def op_read_psor_status(self):
        """The processor status and the system clock [p.10-103]."""
        return self.unit.part(5, "DP", 2, 2, False) | self.system_clock << 16
