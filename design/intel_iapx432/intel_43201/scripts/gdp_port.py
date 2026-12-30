"""Reference model of the conditional and surrogate port operators with the port sub-operators.

Written from 171860-004 pp.9-33, 9-50 to 9-58 and 10-89 to 10-98 and 12-33 without any RTL. It is a part of
gdp_core.Core; check_ports.py also compares it alone with the emulator. Rules that the manual leaves open have B numbers of
the 43202 ledger. In deadline and delay ports the deadline of an entry is relative to the entry before it [p.9-54].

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
FIFO, PRIORITY, DEADLINE, DELAY = 0, 1, 2, 3
LEAST_DEADLINE, PORT_TIME = -16384, 10              # of the port data part [p.9-53]


SURROGATES = {"SUR_SEND", "SUR_RECEIVE"}
NAMES = {"COND_SEND", "COND_RECEIVE"} | SURROGATES
SURROGATE_RIGHT = 1 << 1                              # of a carrier [p.9-11]
CARRIER_FAULT, DESTINATION_RIGHTS, CARRIER_LOCK, CARRIER_QUEUED = 0x0205, 0x0207, 0x0209, 0x020C
SURROGATE_CARRIER = 2                                 # carrier type [p.9-57]
LIMIT = 64                                             # entries of a queue, carriers that forward one another


class Unmodelled(Exception):
    """A case that the model does not cover: a stopped processor, or queues that never end."""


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

    def port_lock(self, s, code, word=None):
        """Object Locking by the processor [pp.9-9, 10-63]."""
        word = self.field(5, 2) & 0xFF00 | 1 if word is None else word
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
    def signed(self, offset):
        value = self.field(8, offset)
        return value - 0x10000 if value & 0x8000 else value

    def age(self):
        """The deadline of the head entry goes down by the time since the last update (B82). Returns it."""
        head, deadline = self.field(8, 6), 0
        if head:
            elapsed = self.system_clock - self.field(8, PORT_TIME) & 0xFFFF
            deadline = self.signed(head + 2) - elapsed
            deadline = max(deadline, LEAST_DEADLINE)
            self.set_field(8, head + 2, deadline & 0xFFFF)
        self.set_field(8, PORT_TIME, self.system_clock & 0xFFFF)
        return deadline

    def enqueue_message(self, ad, queuing):
        discipline = self.field(8, 2) & 3
        entry = self.field(8, 4)
        self.set_field(8, 4, self.field(8, entry))
        self.give(8, entry // 8, ad)
        previous = following = 0
        priority = 0 if discipline == DELAY else queuing >> 16
        deadline = queuing & 0xFFFF
        deadline -= 0x10000 if deadline & 0x8000 else 0
        before = after = 0                             # deadlines summed up to and with the entry behind
        if discipline == FIFO:
            previous, following = self.field(8, 8), 0
        else:
            if discipline >= DEADLINE:
                self.age()
            following = self.field(8, 6)
            for _ in range(LIMIT):                     # higher priority first, then the shorter deadline
                if not following:
                    break
                other = 0 if discipline == DELAY else self.field(8, following + 4)
                after = before + self.signed(following + 2)  # summed in priority ports too [p.9-54]
                if priority > other or discipline >= DEADLINE and priority == other and deadline < after:
                    break
                before = after
                previous, following = following, self.field(8, following)
            else:
                raise Unmodelled("a queue that does not end")
        self.set_field(8, entry, following)
        self.set_field(8, previous or 6, entry)            # the head, or the link of the entry before
        if not following:
            self.set_field(8, 8, entry)
        elif discipline >= DEADLINE:
            self.set_field(8, following + 2, after - deadline & 0xFFFF)
        if discipline != FIFO:
            self.set_field(8, entry + 2, priority << 16 | deadline - before & 0xFFFF, 4)

    def dequeue_message(self):
        """None if the port is a delay port whose head entry has time left."""
        discipline = self.field(8, 2) & 3
        if discipline >= DEADLINE and self.age() > 0 and discipline == DELAY:
            return None
        head = self.field(8, 6)
        ad = self.ad_in(8, head // 8)
        following = self.field(8, head)
        self.set_field(8, 6, following)
        if not following:
            self.set_field(8, 8, 0)
        elif discipline >= DEADLINE:
            left = self.field(8, head + 2)
            self.set_field(8, following + 2, left + self.field(8, following + 2) & 0xFFFF)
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

    def release(self):
        """Unlock the current carrier S9. It is in no queue: no Current Port (B70)."""
        self.put_ad(9, 1, 0)
        self.port_unlock(9)

    # ------------------------------------------------------- Send and Receive
    def send_common(self, port_ad, message, queuing, carrier_ad, conditional, depth=0, surrogate=False):
        """S8 the port, S9 the current carrier. Returns False if a conditional send finds no room."""
        try:
            self.port_lock(8, PORT_LOCK)
        except adr.Fault as f:
            if surrogate and f.code == PORT_LOCK:      # the surrogate carrier is free again (B75)
                self.port_unlock(9)
            raise
        waiter = self.ad_in(8, 0)
        if not self.field(8, 6) and waiter & VALID:
            status = self.pstatus
            if status & (FIRST_DONE | NULL_SECOND):
                self.release()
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
                self.release()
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

    def receive_common(self, port_ad=None, carrier_ad=None, surrogate=None):
        """S8 the port, S9 the current carrier. Without carrier_ad the receive is conditional. Returns
        the message, or None."""
        surrogate = carrier_ad is not None if surrogate is None else surrogate
        try:
            self.port_lock(8, PORT_LOCK)
        except adr.Fault as f:
            if surrogate and f.code == PORT_LOCK:
                self.port_unlock(9)
            raise
        waiter = self.ad_in(8, 0)
        if not self.field(8, 6):                       # empty; waiters here are receivers (D2)
            return self.wait_for_message(port_ad, carrier_ad, surrogate)
        message = self.dequeue_message()
        if message is None:                            # a delay port: nothing has expired
            if waiter & VALID and carrier_ad is not None:
                raise Unmodelled("a receiver that would wait at a full delay port")
            if waiter & VALID:
                self.port_unlock(8)
                self.events.add("port empty")
                return None
            return self.wait_for_message(port_ad, carrier_ad, surrogate)
        self.give(9, 6, message)
        self.set_field(9, 2, self.field(9, 2) | RECEIVED | UNBLOCKED)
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

    def wait_for_message(self, port_ad, carrier_ad, surrogate):
        if carrier_ad is not None:                     # not a conditional receive
            self.set_field(9, 2, self.field(9, 2) & ~(RECEIVED | UNBLOCKED))
            self.enqueue_carrier(port_ad, carrier_ad)
            self.events.add("surrogate waits" if surrogate else "carrier waits")
        self.port_unlock(8)
        self.events.add("port empty")
        return None

    # -------------------------------------------------------- surrogate carriers
    def surrogate(self, port, second_selector, carrier_selector, message_selector=None):
        """Surrogate Common [p.10-90]. Every check comes before the first store, the lock of the
        carrier included (B74). Returns the carrier's AD and the message."""
        unit = self.unit
        ad = unit.select(carrier_selector)
        if not ad & VALID or not ad & SURROGATE_RIGHT:
            raise adr.Fault(CARRIER_FAULT, carrier_selector)
        carrier, offset = self.base_of(ad)             # a refinement stands for its carrier
        self.resolve_carrier(9, carrier)
        if self.field(9, 2) & 3 != SURROGATE_CARRIER:
            raise adr.Fault(CARRIER_FAULT, carrier_selector)
        second = unit.select(second_selector)
        if second & VALID:
            if not second & SEND_RIGHT:
                raise adr.Fault(DESTINATION_RIGHTS, second_selector)
            unit.resolve(10, second, kind=PORT)
            if unit.s[10].level != unit.s[8].level:
                raise adr.Fault(LEVEL_FAULT, second_selector)
        if unit.s[9].level != unit.s[8].level:
            raise adr.Fault(LEVEL_FAULT, carrier_selector)
        message = None
        if message_selector is not None:
            message = self.message(message_selector)
        self.port_lock(9, CARRIER_LOCK)
        if self.ad_in(9, 1) & VALID:                   # it names a port: it waits there
            self.port_unlock(9)
            raise adr.Fault(CARRIER_QUEUED, carrier_selector)
        if not second & VALID:
            self.pstatus |= NULL_SECOND
        self.put_ad(9, 2, second)
        if (carrier ^ ad) & INDICES:
            self.events.add("surrogate through a refinement")
        return carrier, message

    def forward_surrogate(self, carrier_ad):
        self.resolve_carrier(9, carrier_ad)
        self.forward(carrier_ad, 0)

    def message(self, selector):
        ad = self.unit.select(selector)
        if not ad & VALID:
            raise adr.Fault(adr.AD_INVALID, selector)
        self.unit.resolve(12, ad)
        if self.unit.s[12].level < self.unit.s[8].level:
            raise adr.Fault(LEVEL_FAULT, selector)
        return ad

    def op_sur_send(self, port_selector, message_selector, word):
        port, _ = self.port_start(port_selector, SEND_RIGHT)
        carrier, message = self.surrogate(port, word & 0xFFFF, word >> 16, message_selector)
        self.send_common(port, message, self.field(9, 8, 4), carrier, False, surrogate=True)
        if self.pstatus & FIRST_DONE and not self.pstatus & NULL_SECOND:
            self.forward_surrogate(carrier)
        self.port_done()

    def op_sur_receive(self, port_selector, word):
        port, _ = self.port_start(port_selector, RECEIVE_RIGHT)
        carrier, _ = self.surrogate(port, word & 0xFFFF, word >> 16)
        if self.receive_common(port, carrier) is not None:
            self.forward_surrogate(carrier)
        self.port_done()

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
        message = self.message(message_selector)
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
