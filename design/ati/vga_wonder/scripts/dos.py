"""A DOS stub for ATI's utilities: program loading and the INT 21h calls they make.

Mixed into a trace_rom.Card subclass. Files do not exist: every open fails.
A call that is not handled is recorded in `unknown`.
"""
from unicorn.x86_const import (UC_X86_REG_AX, UC_X86_REG_BX, UC_X86_REG_CS, UC_X86_REG_CX, UC_X86_REG_DS,
                               UC_X86_REG_DX, UC_X86_REG_ES, UC_X86_REG_FLAGS, UC_X86_REG_IP,
                               UC_X86_REG_SP, UC_X86_REG_SS)

PSP = 0x2000           # utilities load here; a TSR stays
ENV = 0x1F00
APP = 0x6000           # test programs
TICK = 0x1E00          # the stub's INT 8 handler
HEAP, TOP = 0x5000, 0x9F00                          # for AH=48h


class Dos:
    def call(self, code, seg=0, off=0x7D00):
        self.mu.ctl_flush_tb()           # programs are reloaded at the same address
        return super().call(code, seg, off)

    def intr(self, mu, n, u):
        if n not in (0x20, 0x21, 0x27):
            return super().intr(mu, n, u)
        ax = mu.reg_read(UC_X86_REG_AX)
        fn, al = ax >> 8, ax & 0xFF
        dx, ds = mu.reg_read(UC_X86_REG_DX), mu.reg_read(UC_X86_REG_DS)
        if n != 0x21 or fn in (0x00, 0x31, 0x4C):
            self.exited = True
            mu.emu_stop()
            return
        carry = 0
        if fn == 0x35:
            vec = int.from_bytes(mu.mem_read(al * 4, 4), "little")
            mu.reg_write(UC_X86_REG_ES, vec >> 16)
            mu.reg_write(UC_X86_REG_BX, vec & 0xFFFF)
        elif fn == 0x25:
            mu.mem_write(al * 4, dx.to_bytes(2, "little") + ds.to_bytes(2, "little"))
        elif fn == 0x09:
            s = bytes(mu.mem_read((ds << 4) + dx, 1024))
            self.text += s[:s.find(b"$")].decode("latin-1")
        elif fn in (0x02, 0x06):
            if fn == 0x02 or dx & 0xFF != 0xFF:
                self.text += chr(dx & 0xFF)
        elif fn == 0x40:                                   # write to a handle
            count = mu.reg_read(UC_X86_REG_CX)
            self.text += bytes(mu.mem_read((ds << 4) + dx, count)).decode("latin-1")
            mu.reg_write(UC_X86_REG_AX, count)
        elif fn == 0x48:                                   # allocate BX paragraphs
            want = mu.reg_read(UC_X86_REG_BX)
            if self.heap + want <= TOP:
                mu.reg_write(UC_X86_REG_AX, self.heap)
                self.heap += want + 1
            else:
                mu.reg_write(UC_X86_REG_AX, 8)
                mu.reg_write(UC_X86_REG_BX, max(TOP - self.heap, 0))
                carry = 1
        elif fn == 0x30:
            mu.reg_write(UC_X86_REG_AX, 0x0005)
        elif fn == 0x19:
            mu.reg_write(UC_X86_REG_AX, ax & 0xFF00 | 2)   # drive C
        elif fn == 0x33:
            mu.reg_write(UC_X86_REG_DX, dx & 0xFF00)
        elif fn == 0x44:                                   # handles are the console
            mu.reg_write(UC_X86_REG_DX, 0x80D3)
        elif fn in (0x3C, 0x3D, 0x41, 0x43, 0x4E, 0x4F):   # no files
            mu.reg_write(UC_X86_REG_AX, 2)
            carry = 1
        elif fn not in (0x0C, 0x1A, 0x3E, 0x49, 0x4A):
            self.unknown.append(fn)
            carry = 1
        flags = mu.reg_read(UC_X86_REG_FLAGS)
        mu.reg_write(UC_X86_REG_FLAGS, flags & ~1 | carry)

    def run_program(self, image, tail=""):
        """Run a .COM or .EXE image with command tail `tail`; True if it exits."""
        mu = self.mu
        mu.ctl_flush_tb()
        self.exited, self.text, self.unknown, self.heap = False, "", [], HEAP
        mu.mem_write(ENV << 4, b"PATH=\0\0\x01\0C:\\ATI.EXE\0")
        psp = bytearray(256)
        psp[0:4] = b"\xcd\x20\x00\xa0"
        psp[0x2C:0x2E] = ENV.to_bytes(2, "little")
        line = (" " + tail if tail else "").encode()
        psp[0x80] = len(line)
        psp[0x81:0x82 + len(line)] = line + b"\r"
        mu.mem_write(PSP << 4, bytes(psp))
        if image[:2] == b"MZ":
            h = [int.from_bytes(image[i:i + 2], "little") for i in range(0, 28, 2)]
            last, pages, nrel, hdr, ss, sp, ip, cs, rel = (h[1], h[2], h[3], h[4], h[7], h[8],
                                                           h[10], h[11], h[12])
            size = pages * 512 - (512 - last if last else 0)
            load = PSP + 16
            body = bytearray(image[hdr * 16:size])
            for i in range(nrel):
                off, seg = (int.from_bytes(image[rel + 4 * i + k:rel + 4 * i + k + 2], "little")
                            for k in (0, 2))
                at = seg * 16 + off
                val = (int.from_bytes(body[at:at + 2], "little") + load) & 0xFFFF
                body[at:at + 2] = val.to_bytes(2, "little")
            mu.mem_write(load << 4, bytes(body))
            regs = (((load + cs) & 0xFFFF), ip, (load + ss) & 0xFFFF, sp)
        else:
            mu.mem_write((PSP << 4) + 256, image)
            regs = (PSP, 0x100, PSP, 0xFFFE)
        mu.reg_write(UC_X86_REG_FLAGS, 0x202)
        for r, v in ((UC_X86_REG_CS, regs[0]), (UC_X86_REG_SS, regs[2]), (UC_X86_REG_SP, regs[3]),
                     (UC_X86_REG_DS, PSP), (UC_X86_REG_ES, PSP), (UC_X86_REG_AX, 0)):
            mu.reg_write(r, v)
        # timer: the motherboard BIOS stub's INT 8 calls INT 1Ch, as a PC does
        mu.mem_write(TICK << 4, b"\xcd\x1c\xcf")
        mu.mem_write(8 * 4, (TICK << 16).to_bytes(4, "little"))
        at = (regs[0] << 4) + regs[1]
        for tick in range(1500):
            mu.emu_start(at, 0x100000, count=20_000)
            if self.exited:
                break
            cs, ip = mu.reg_read(UC_X86_REG_CS), mu.reg_read(UC_X86_REG_IP)
            if mu.reg_read(UC_X86_REG_FLAGS) & 0x200:
                super().intr(mu, 8, None)
                mu.mem_write(0x46C, tick.to_bytes(4, "little"))
                cs, ip = mu.reg_read(UC_X86_REG_CS), mu.reg_read(UC_X86_REG_IP)
            at = (cs << 4) + ip
        return self.exited and not self.unknown
