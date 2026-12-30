"""Reference model of the operators that suspend a process (SEND, RECEIVE, SEND PROCESS) and of the
selection and binding of the next one.

Written from 171860-004 pp.5-1 to 5-8, 9-31, 9-35 to 9-42, 9-57, 9-58, 10-93, 10-94 and 10-100
without any RTL. The manual gives no algorithm for suspension, selection and binding; where it says
nothing the order follows the AdaPX emulator, and the ledger B numbers of the 43202 say so. It is a part
of gdp_core.Core; check_switch.py also compares it alone with AdaPX. Delay ports, service periods and idling need stage 10.

Unit of the address model: S0 context, S4 process, S5 processor, as ever.
"""
import gdp_address as adr
import gdp_port as port

VALID, INDICES = 1, 0xFFF0FFF0
CONTEXT, PROCESS, PORT, CARRIER = 4, 5, 7, 8           # system types [p.9-22]
NAMES = {"SEND", "RECEIVE", "SEND_PRCS", "DELAY_PRCS"}
UNDERFLOW = 0x0002
PERIOD_COUNT, SERVICE_PERIOD, CLOCK = 16, 18, 22      # process object, data part [pp.9-39, 9-42]
SEND_PROCESS_RIGHT = 1 << 3                            # of a port [p.9-11]
UNBOUND, FAULTED, WAITING = 1 << 0, 1 << 1, 1 << 7     # process status [pp.9-40, 9-41]
IDLE, SUSPENSION, EXECUTION, STOPPED = 1, 5, 4, 1 << 6 # processor status [p.9-31]
PROCESS_LOCK = 0x0601


class Switching(port.Ports):
    def processor_state(self, state):
        self.set_field(5, 2, self.field(5, 2) & 0xFFF0 | state)

    # ---------------------------------------------------------------- operators
    def op_send(self, port_selector, message_selector):
        """SEND [p.10-93]. Returns the AD of the context that runs next, or None to go on."""
        ad, carrier = self.port_start(port_selector, port.SEND_RIGHT)
        message = self.message(message_selector)
        self.send_common(ad, message, 0, carrier, False)
        if self.pstatus & port.FIRST_DONE:
            self.port_done()
            return None
        return self.switch_process()

    def op_receive(self, port_selector):
        """RECEIVE [p.10-94]."""
        ad, carrier = self.port_start(port_selector, port.RECEIVE_RIGHT)
        message = self.receive_common(ad, carrier, surrogate=False)
        if message is not None:
            self.give(0, 13, message)
            self.port_done()
            return None
        self.pstatus |= WAITING
        return self.switch_process()

    def op_send_prcs(self, port_selector):
        """SEND PROCESS [p.10-100]: the process carrier takes the second message to the port."""
        ad, carrier = self.port_start(port_selector, SEND_PROCESS_RIGHT)
        self.pstatus |= port.FIRST_DONE | port.NULL_SECOND
        self.put_ad(9, 2, 0)
        queuing, message = self.field(9, 8, 4), self.ad_in(9, 4)
        self.send_common(ad, message, queuing, carrier, False)
        return self.switch_process()

    def op_delay_prcs(self, delay):
        """DELAY PROCESS [p.10-99]. The delay is the deadline at the delay port. It must be positive: a
        short-integer underflow otherwise, as in AdaPX (B83)."""
        unit = self.unit
        if not delay or delay & 0x8000:
            raise adr.Fault(UNDERFLOW)
        carrier = self.ad_in(5, 0)
        self.resolve_carrier(9, carrier)
        second = self.ad_in(9, 2)
        self.pstatus = self.field(4, 20)             # the two port bits are not set here (B83)
        normal = not self.field(5, 2) >> 4 & 3
        target = self.ad_in(5, 7) if normal else second
        if not target & VALID:
            raise adr.Fault(adr.AD_INVALID)
        unit.resolve(8, target, kind=PORT)             # every check before the first store (B46)
        if normal:                                     # the second port is put aside
            self.put_ad(9, 3, second)
            queuing = delay
        else:
            queuing = self.field(9, 8, 4)
        self.put_ad(9, 2, 0)
        message = self.ad_in(9, 4)
        self.send_common(target, message, queuing, carrier, False)
        return self.switch_process()

    def time_out(self):
        """The service period has ended: the process goes to its dispatching port, or after its last
        period to its scheduling port (B22, B84). AdaPX has no such thing."""
        unit = self.unit
        self.events.add("timeout")
        count = self.field(4, PERIOD_COUNT)
        target = self.ad_in(4, 7 if not count else 6)
        if count not in (0, 0xFFFF):
            self.set_field(4, PERIOD_COUNT, count - 1)
        carrier = self.ad_in(5, 0)
        self.resolve_carrier(9, carrier)
        self.pstatus = self.field(4, 20) | port.FIRST_DONE | port.NULL_SECOND
        self.put_ad(9, 2, 0)
        queuing, message = self.field(9, 8, 4), self.ad_in(9, 4)
        if not target & VALID:
            raise adr.Fault(adr.AD_INVALID)
        unit.resolve(8, target, kind=PORT)
        self.send_common(target, message, queuing, carrier, False)
        self.switch_process()

    def serve_delay_port(self, port_ad):
        """The carriers whose delay has passed go on to the ports that they had put aside [pp.5-9,
        10-99, 12-30]."""
        unit = self.unit
        unit.resolve(8, port_ad, kind=PORT)
        if not self.field(8, 6):
            return
        self.port_lock(8, port.PORT_LOCK)
        for _ in range(port.LIMIT):
            carrier = self.dequeue_message()
            if carrier is None:
                break
            self.resolve_carrier(9, carrier)
            saved = self.ad_in(9, 3)
            self.put_ad(9, 3, 0)
            self.put_ad(9, 2, saved)
            self.port_unlock(8)
            self.events.add("delay over")
            self.pstatus = port.FIRST_DONE
            self.forward(carrier, 0)
            port_ad = self.ad_in(5, 7)                 # the registers have been used otherwise
            unit.resolve(8, port_ad, kind=PORT)
            self.port_lock(8, port.PORT_LOCK)
            if not self.field(8, 6):
                break
        else:
            raise port.Unmodelled("a delay port that does not end")
        self.port_unlock(8)

    # --------------------------------------------------------------- switching
    def switch_process(self):
        self.suspend()
        try:                                           # faults from here on are of the processor level: stage 10
            return self.dispatch()
        except adr.Fault as f:
            raise port.Unmodelled(f"fault {f.code:04x} in selection or binding") from f

    def suspend(self):
        """The context and process caches go to memory [p.6-4]; the process is unbound. From here the
        processor has no context."""
        self.save_context()
        self.pstatus |= UNBOUND
        self.set_field(4, 20, self.pstatus)
        self.set_field(4, CLOCK, self.field(4, CLOCK, 4) + self.used & 0xFFFFFFFF, 4)
        self.set_field(4, 0, 0)                        # the process is free for another processor
        self.put_ad(5, 0, 0)
        self.processor_state(SUSPENSION)
        self.unit.s[0] = None
        self.events.add("suspended")

    def dispatch(self):
        """Selection and binding. Returns the AD of the context to run, or None: the processor idles."""
        unit = self.unit
        if self.field(5, 2) & STOPPED:
            raise port.Unmodelled("a stopped processor")
        delay = self.ad_in(5, 7)
        if delay & VALID:
            self.serve_delay_port(delay)
        waiting, dispatching = self.ad_in(5, 4), self.ad_in(5, 5)
        if not waiting & VALID or not dispatching & VALID:
            return self.idle()
        unit.resolve(9, waiting, kind=CARRIER)         # the processor carrier
        status = self.field(9, 2)
        if status & 3:
            raise port.Unmodelled("a processor carrier of another type")
        if not status & port.RECEIVED:
            if self.ad_in(9, 1) & VALID:
                return self.idle()
            unit.resolve(8, dispatching, kind=PORT)
            self.pstatus = 0
            if self.receive_common(dispatching, waiting, surrogate=False) is None:
                return self.idle()                     # its carrier waits at the port
        waiting = self.ad_in(5, 4)
        unit.resolve(9, waiting, kind=CARRIER)
        chosen = self.ad_in(9, 6)
        unit.resolve(9, chosen, kind=CARRIER)
        if self.field(9, 2) & 3 != 1:
            raise port.Unmodelled("no process carrier at the dispatching port")
        unit.resolve(4, self.ad_in(9, 7), kind=PROCESS)
        mine = self.field(5, 2) & 0xFF00 | 1
        if self.field(4, 0) != mine:
            self.port_lock(4, PROCESS_LOCK, mine)
        status = self.field(4, 20)
        context = self.ad_in(4, 3)
        unit.resolve(11, context, kind=CONTEXT)
        saved = self.ad_in(9, 3)
        restore = status & FAULTED or saved & VALID
        restart = self.field(9, 16)                    # Process Fault Restart Area [p.9-58]
        if restart & 1:
            status = restart
            for offset in (2, 4, 6):
                self.set_field(11, offset, self.field(9, 16 + offset))
            self.set_field(9, 16, restart & ~1)
            self.events.add("restart")
        if status & WAITING:
            if not self.field(9, 2) & port.RECEIVED:
                raise port.Unmodelled("waiting without a message")
            self.give(11, 13, self.ad_in(9, 6))
            self.put_ad(9, 6, 0)
            self.set_field(9, 2, self.field(9, 2) & ~port.RECEIVED)
            self.events.add("message taken along")
        self.pstatus = status & ~(WAITING | UNBOUND)
        self.set_field(4, 20, self.pstatus)
        self.process_status = self.pstatus
        if restore:
            self.put_ad(9, 2, self.ad_in(9, 3))
            self.put_ad(9, 3, 0)
        else:
            self.put_ad(9, 2, self.ad_in(4, 6))        # later forwarding goes to the dispatching port
        unit.resolve(13, waiting, kind=CARRIER)
        self.put_ad(13, 6, 0)
        self.set_field(13, 2, self.field(13, 2) & ~port.RECEIVED)
        self.put_ad(5, 0, chosen)
        self.period, self.used = self.field(4, SERVICE_PERIOD), 0
        self.processor_state(EXECUTION)
        self.events.add("bound")
        self.enter_context()
        return context

    def idle(self):
        self.processor_state(IDLE)
        self.events.add("idle")
        return None
