"""Reference model of CONDITIONAL SEND and CONDITIONAL RECEIVE with the port sub-operators.

Written from 171860-004 pp.9-33, 9-50 to 9-58 and 10-89 to 10-96 without any RTL. It is a part of
gdp_core.Core; check_ports.py also compares it alone with the emulator. Rules that the manual leaves open have B numbers of
the 43202 ledger. Ports of the deadline and delay disciplines are not modelled: they need the
processor clock of stage 10.

Unit of the address model; S8 port, S9 current carrier, S10 message, S11 PCO.
"""
import gdp_address as adr

VALID, DELETE, INDICES = 1, 1 << 16, 0xFFF0FFF0
PROCESS_TYPE, PORT, CARRIER, PCO = 5, 7, 8, 16
SEND_RIGHT, RECEIVE_RIGHT = 1 << 1, 1 << 2             # [p.9-11]
PORT_RIGHTS, LEVEL_FAULT, PORT_LOCK = 0x0206, 0x0204, 0x020A
NULL_SECOND, FIRST_DONE = 1 << 14, 1 << 15             # process status
RECEIVED, UNBLOCKED = 1 << 2, 1 << 3                   # carrier status
RETRIES = 32
FIFO, PRIORITY = 0, 1


NAMES = {"COND_SEND", "COND_RECEIVE"}
LIMIT = 64                                             # entries of a queue, carriers that forward one another


class Unmodelled(Exception):
    """A case that the model does not cover: a deadline or delay port, or queues that never end."""


class Ports:
    """Registers S0 context, S4 process and S5 processor are loaded."""

    # ------------------------------------------------------------- small steps
    def ad_in(self, s, index):
        return self.unit.part(s, "AP", index, 4, False)

    def put_ad(self, s, index, ad):
        self.unit.part(s, "AP", index, 4, True, ad)

    def field(self, s, offset, size=2):
        return self.unit.part(s, "DP", offset & 0xFFFF, size, False)

    def set_field(self, s, offset, value, size=2):
        self.unit.part(s, "DP", offset & 0xFFFF, size, True, value)

    def port_lock(self, s, code):
        """Object Locking by the processor [pp.9-9, 10-63]."""
        word = self.field(5, 2) & 0xFF00 | 1
        for _ in range(RETRIES + 1):
            old = self.unit.part(s, "DP", 0, 2, False, half=1)
            free = not old & 3
            self.unit.part(s, "DP", 0, 2, True, word if free else old, half=2)
            if free:
                return
        raise adr.Fault(code)

    def port_unlock(self, s):
        self.set_field(s, 0, 0)

    def give(self, s, index, ad):
        """An access descriptor into an object: Copied is set, Delete Rights given."""
        self.unit.copied(ad)
        self.put_ad(s, index, ad | DELETE if ad & VALID else ad)

    # ---------------------------------------------------------- message queue
    def enqueue_message(self, ad, queuing):
        discipline = self.field(8, 2) & 3
        if discipline > PRIORITY:
            raise Unmodelled("deadline and delay ports")
        entry = self.field(8, 4)
        self.set_field(8, 4, self.field(8, entry))
        self.give(8, entry // 8, ad)
        previous, following = 0, self.field(8, 6)
        if discipline == FIFO:
            previous, following = self.field(8, 8), 0
        else:
            for _ in range(LIMIT):                     # higher priority first, equal ones in order
                if not following:
                    break
                if queuing >> 16 > self.field(8, following + 4):
                    break
                previous, following = following, self.field(8, following)
            else:
                raise Unmodelled("a queue that does not end")
            self.set_field(8, entry + 2, queuing, 4)
        self.set_field(8, entry, following)
        self.set_field(8, previous or 6, entry)            # the head, or the link of the entry before
        if not following:
            self.set_field(8, 8, entry)

    def dequeue_message(self):
        if self.field(8, 2) & 3 > PRIORITY:
            raise Unmodelled("deadline and delay ports")
        head = self.field(8, 6)
        ad = self.ad_in(8, head // 8)
        following = self.field(8, head)
        self.set_field(8, 6, following)
        if not following:
            self.set_field(8, 8, 0)
        self.set_field(8, head, self.field(8, 4))
        self.set_field(8, 4, head)
        self.put_ad(8, head // 8, 0)
        return ad

    # ---------------------------------------------------------------- carriers
    def resolve_carrier(self, s, ad):
        self.unit.resolve(s, ad, kind=CARRIER)

    def dequeue_carrier(self):
        """S9 := the carrier at the head of the queue of the port S8."""
        first = self.ad_in(8, 0)
        self.resolve_carrier(9, first)
        following = self.ad_in(9, 0)
        self.put_ad(8, 0, following)
        if not following & VALID:
            self.put_ad(8, 1, 0)
        self.put_ad(9, 0, 0)
        self.put_ad(9, 1, 0)
        return first

    def enqueue_carrier(self, port_ad, carrier_ad):
        tail = self.ad_in(8, 1)
        if tail & VALID:
            self.resolve_carrier(12, tail)
            self.put_ad(12, 0, carrier_ad)
        else:
            self.put_ad(8, 0, carrier_ad)
        self.put_ad(8, 1, carrier_ad)
        self.put_ad(9, 1, port_ad)

    def forward(self, carrier_ad, depth):
        """Forward Carrier [p.10-90] of the carrier S9, and of those that this wakes."""
        if depth > LIMIT:
            raise Unmodelled("carriers that forward one another")
        second = self.ad_in(9, 2)
        if not second & VALID:
            self.port_unlock(9)
            return
        self.events.add("forwarded")
        self.unit.resolve(8, second, kind=PORT)
        self.put_ad(9, 1, second)
        self.put_ad(9, 2, 0)
        message = self.ad_in(9, 4)
        queuing = self.field(9, 8, 4)
        self.send_common(second, message, queuing, carrier_ad, False, depth + 1)

    def wake(self):
        """A Wake-Up IPC to the processor that the carrier S9 carries [pp.6-5, 9-33]."""
        self.unit.resolve(11, self.ad_in(9, 8), kind=PCO)
        word = self.field(5, 2) & 0xFF00 | 1           # before the read-modify-write
        old = self.unit.part(11, "DP", 0, 2, False, half=1)
        free = not old & 3
        self.unit.part(11, "DP", 0, 2, True, word if free else old, half=2)
        if free:                                       # B71: a locked or busy object: no message
            if not self.field(11, 4):
                self.set_field(11, 4, self.field(11, 6))
                self.set_field(11, 2, 0)
                self.unit.access(adr.WRITE, 2, 2, self.field(11, 8), space=1)
                self.events.add("wake-up")
            self.port_unlock(11)

    # ------------------------------------------------------- Send and Receive
    def send_common(self, port_ad, message, queuing, carrier_ad, conditional, depth=0):
        """S8 the port, S9 the current carrier. Returns False if a conditional send finds no room."""
        self.port_lock(8, PORT_LOCK)
        waiter = self.ad_in(8, 0)
        if not self.field(8, 6) and waiter & VALID:
            status = self.pstatus
            if status & (FIRST_DONE | NULL_SECOND):
                self.port_unlock(9)
            self.dequeue_carrier()
            self.give(9, 6, message)
            self.set_field(9, 2, self.field(9, 2) | RECEIVED | UNBLOCKED)
            self.pstatus |= FIRST_DONE
            self.port_unlock(8)
            self.events.add("receiver waiting")
            if not self.field(9, 2) & 3:                # a processor carrier
                self.wake()
                self.port_unlock(9)
            else:
                self.forward(waiter, depth)
            return True
        if self.field(8, 4):
            self.enqueue_message(message, queuing)
            if self.pstatus & (FIRST_DONE | NULL_SECOND):
                self.port_unlock(9)
            self.pstatus |= FIRST_DONE
            self.port_unlock(8)
            self.events.add("queued")
            return True
        if not conditional:
            self.give(9, 5, message)
            self.set_field(9, 4, queuing, 4)
            self.set_field(9, 2, self.field(9, 2) | UNBLOCKED)
            self.enqueue_carrier(port_ad, carrier_ad)
            self.events.add("sender blocked")
        self.port_unlock(8)
        self.events.add("port full")
        return False

    def receive_common(self):
        """Conditional only. S8 the port, S9 the current carrier. Returns the message, or None."""
        self.port_lock(8, PORT_LOCK)
        waiter = self.ad_in(8, 0)
        if not self.field(8, 6):                        # empty; waiters here are receivers (D2)
            self.port_unlock(8)
            self.events.add("port empty")
            return None
        message = self.dequeue_message()
        carrier = 9
        self.give(carrier, 6, message)
        self.set_field(carrier, 2, self.field(carrier, 2) | RECEIVED | UNBLOCKED)
        self.pstatus |= FIRST_DONE
        if waiter & VALID:                             # a blocked sender: its message gets the room
            waiter = self.dequeue_carrier()
            self.enqueue_message(self.ad_in(9, 5), self.field(9, 4, 4))
            self.put_ad(9, 5, 0)
            self.port_unlock(8)
            self.events.add("sender released")
            self.forward(waiter, 0)
        else:
            self.port_unlock(8)
        return message

    # --------------------------------------------------------------- operators
    def port_start(self, selector, right):
        """The current carrier into S9, the port of the instruction into S8. Returns the port's AD."""
        unit = self.unit
        carrier = self.ad_in(5, 0)                     # the current process carrier of the processor
        self.resolve_carrier(9, carrier)
        ad = unit.select(selector)
        if not ad & VALID:
            raise adr.Fault(adr.AD_INVALID, selector)
        if not ad & right:
            raise adr.Fault(PORT_RIGHTS, selector)
        unit.resolve(8, ad, kind=PORT)
        self.pstatus = self.field(4, 20) & ~(FIRST_DONE | NULL_SECOND)
        return ad, carrier

    def port_done(self):
        self.set_field(4, 20, self.pstatus)
        self.process_status = self.pstatus

    def op_cond_send(self, port_selector, message_selector):
        port, carrier = self.port_start(port_selector, SEND_RIGHT)
        message = self.unit.select(message_selector)
        if not message & VALID:
            raise adr.Fault(adr.AD_INVALID, message_selector)
        self.unit.resolve(10, message)
        if self.unit.s[10].level < self.unit.s[8].level:
            raise adr.Fault(LEVEL_FAULT, message_selector)
        done = self.send_common(port, message, 0, carrier, conditional=True)
        self.port_done()
        return int(done)

    def op_cond_receive(self, port_selector):
        self.port_start(port_selector, RECEIVE_RIGHT)
        message = self.receive_common()
        if message is not None:
            self.give(0, 13, message)                  # Interprocess Message of the context
        self.port_done()
        return int(message is not None)
