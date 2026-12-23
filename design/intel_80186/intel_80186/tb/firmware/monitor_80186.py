#!/usr/bin/env python3
"""80186/80188 boot monitor ROM (self-checking firmware).

Emits a 4 KiB image mapped at physical FF000h-FFFFFh (reset vector at
FFFF0h).  Every check is executed by the RTL; failures record the failing test
id at 0000:0402 and the signature DEAD at 0000:0400.  Success writes 1860h to
0000:0400.  Markers (OUT E0h) let the pin-level bench stimulate the chip
(HOLD, INT pins, TMR IN, DRQ, ...) and verify bus/pin behaviour per phase.

Authority for every programmed value: Intel 80186/80188 datasheet 270429 and
the Peripheral Control Block register map used in spec/spec.md section 4.
"""
import sys
from pathlib import Path
from asm80186 import Asm

BASE = 0xFF000
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('monitor_80186.bin')
a = Asm(0)
PCB = 0xFF00  # reset-time PCB I/O base (RELREG = 20FFh)


def marker(n):
    a.mov_r8('al', n); a.out_imm8_al(0xe0)


def pcb(off, value):
    a.outw(PCB | off, value)


def pcb_read(off):
    a.inw(PCB | off)


_n = [0]


def uniq(prefix):
    _n[0] += 1
    return f'{prefix}{_n[0]}'


def fail_if_ne_ax(value, ident):
    ok = uniq('ok')
    a.alu_ax_imm('cmp', value); a.jcc('z', ok)
    a.mov_r16('ax', ident); a.jmp_near('fail'); a.label(ok)


def check_reg(reg, value, ident):
    ok = uniq('ok')
    a.cmp_r16_imm(reg, value); a.jcc('z', ok)
    a.mov_r16('ax', ident); a.jmp_near('fail'); a.label(ok)


def check_mem(addr, value, ident):
    a.mov_ax_mem(addr); fail_if_ne_ax(value, ident)


def wait_mem_ge(addr, value, iterations, ident):
    loop, done = uniq('w'), uniq('wd')
    a.mov_r16('cx', iterations)
    a.label(loop)
    a.alu_mem_imm('cmp', addr, value); a.jcc('nb', done)
    a.loop(loop)
    a.mov_r16('ax', ident); a.jmp_near('fail')
    a.label(done)


def delay(iterations):
    loop = uniq('d')
    a.mov_r16('cx', iterations)
    a.label(loop); a.nop(); a.loop(loop)


def touch(seg, off):
    """Write then read back a word through ES:off (works for any physical address)."""
    a.mov_r16('ax', seg); a.mov_sreg_ax('es')
    a.mov_r16('ax', 0xa55a); a.seg_es(); a.mov_mem_ax(off)
    a.mov_r16('ax', 0); a.seg_es(); a.mov_ax_mem(off)
    fail_if_ne_ax(0xa55a, 0x300 + (seg & 0xff))


def isr(label, count_addr, seq_addr=None, eoi=True):
    a.label(label)
    a.push('ax'); a.push('dx')
    a.mov_ax_mem(count_addr); a.inc('ax'); a.mov_mem_ax(count_addr)
    if seq_addr is not None:
        a.mov_mem_ax(seq_addr)
    if eoi:
        a.mov_r16('dx', PCB | 0x22); a.mov_r16('ax', 0x8000); a.out_dx_ax()
    a.pop('dx'); a.pop('ax'); a.iret()


# ------------------------------------------------------------------ start
a.label('start')
a.cli()
a.mov_r16('ax', 0)
a.mov_sreg_ax('ds'); a.mov_sreg_ax('es'); a.mov_sreg_ax('ss')
a.mov_r16('sp', 0x7000); a.cld()
for vec, label in [(2, 'h_nmi'), (5, 'h_bound'), (6, 'h_ud'), (0x0a, 'h_dma0'), (0x0c, 'h_int0'),
                   (0x0d, 'h_int1'), (0x13, 'h_t2'), (0x48, 'h_casc')]:
    a.mov_mem_imm16(vec * 4, label); a.mov_mem_imm16(vec * 4 + 2, 0xff00)
for addr in range(0x400, 0x440, 2):
    a.mov_mem_imm16(addr, 0)

# PH1: RELREG reset value, memory-mapped relocation, back to I/O space.
marker(1)
a.inw(PCB | 0xfe); fail_if_ne_ax(0x20ff, 1)
pcb(0xfe, 0x30ff)                       # M/IO=1, base 0FF00h in memory space
a.mov_ax_mem(0xfffe); fail_if_ne_ax(0x30ff, 2)
a.mov_mem_imm16(0xfffe, 0x20ff)         # store through the memory-mapped PCB
a.inw(PCB | 0xfe); fail_if_ne_ax(0x20ff, 3)

# PH2: 80186 instruction smoke inside the real chip.
marker(2)
for reg, val in [('ax', 0x1111), ('cx', 0x2222), ('dx', 0x3333), ('bx', 0x4444),
                 ('bp', 0x5555), ('si', 0x6666), ('di', 0x7777)]:
    a.mov_r16(reg, val)
a.pusha()
for off, val, ident in [(0x6ffe, 0x1111, 10), (0x6ffc, 0x2222, 11), (0x6ffa, 0x3333, 12), (0x6ff8, 0x4444, 13),
                        (0x6ff6, 0x7000, 14), (0x6ff4, 0x5555, 15), (0x6ff2, 0x6666, 16), (0x6ff0, 0x7777, 17)]:
    check_mem(off, val, ident)
for reg in ['ax', 'cx', 'dx', 'bx', 'bp', 'si', 'di']:
    a.mov_r16(reg, 0)
a.popa()
for reg, val, ident in [('ax', 0x1111, 18), ('cx', 0x2222, 19), ('dx', 0x3333, 20), ('bx', 0x4444, 21),
                        ('bp', 0x5555, 22), ('si', 0x6666, 23), ('di', 0x7777, 24), ('sp', 0x7000, 25)]:
    check_reg(reg, val, ident)
a.mov_r16('cx', 0x1234); a.imul_imm('bx', 'cx', 3); check_reg('bx', 0x369c, 26)
a.mov_r16('ax', 1); a.shl_ax_imm(4); fail_if_ne_ax(0x0010, 27)
a.mov_r8('cl', 33); a.mov_r16('ax', 1); a.shl_ax_cl(); fail_if_ne_ax(2, 28)
a.mov_r16('bp', 0xaaaa); a.enter(8, 0)
check_reg('bp', 0x6ffe, 29); check_reg('sp', 0x6ff6, 30); check_mem(0x6ffe, 0xaaaa, 31)
a.leave(); check_reg('sp', 0x7000, 32); check_reg('bp', 0xaaaa, 33)
a.mov_mem_imm16(0x500, 1); a.mov_mem_imm16(0x502, 10)
a.mov_r16('ax', 5); a.bound('ax', 0x500); check_mem(0x410, 0, 34)
a.mov_r16('ax', 11); a.bound('ax', 0x500); fail_if_ne_ax(11, 36); check_mem(0x410, 1, 35)
a.mov_r16('dx', 0x300); a.mov_r16('di', 0x600); a.mov_r16('cx', 1); a.rep_insb()
a.mov_al_mem(0x600); a.cmp_al_imm(0x5a)
a.jcc('z', 'ins_ok'); a.mov_r16('ax', 37); a.jmp_near('fail'); a.label('ins_ok')
a.mov_r16('si', 0x600); a.mov_r16('dx', 0x301); a.mov_r16('cx', 1); a.rep_outsb()
a.db(0x63); check_mem(0x41c, 1, 38)

# PH3: chip selects, programmed wait states.
marker(3)
pcb(0xa2, 0x03fd)   # LMCS: A19:10 <= 0Fh, one wait state, external READY ignored
pcb(0xa4, 0x403e)   # PACS: base 40000h, two waits, READY ignored
pcb(0xa6, 0x61ff)   # MMCS: base 60000h, three waits, READY ignored
pcb(0xa8, 0x84fc)   # MPCS: 32K MCS block, PCS in memory space, PCS5/6 enabled, zero waits
for seg, off in [(0, 0x0500), (0, 0x5000)]:
    touch(seg, off)
for blk in range(8):
    touch(0x4000, blk * 0x80 + 0x10)
for seg in (0x6000, 0x6200, 0x6400, 0x6600, 0x6800):
    touch(seg, 0x10)
pcb(0xa0, 0xf03c)   # UMCS: A19:10 >= 3C0h, zero waits (covers this ROM)
touch(0xff00, 0x0f00)
a.mov_r16('ax', 0); a.mov_sreg_ax('es')
marker(4)

# PH4: timers.
pcb(0x28, 0x0000)                       # IMASK: unmask everything
pcb(0x66, 0x4000)                       # stop timer 2
pcb(0x62, 20); pcb(0x60, 0)
a.sti()
pcb(0x66, 0xe001)                       # EN, INH, INT, CONT
wait_mem_ge(0x412, 3, 20000, 40)
pcb(0x66, 0x4000); a.cli()
pcb(0x52, 50); pcb(0x50, 0)             # timer 0: ALT=0 continuous, MAXA=50
pcb(0x56, 0xc001)
a.label('t0_poll'); pcb_read(0x56); a.alu_ax_imm('and', 0x20); a.jcc('z', 't0_poll')
pcb(0x56, 0x4000)
marker(5)                               # bench measures TMR OUT1 dual-maxcount waveform
pcb(0x5a, 20); pcb(0x5c, 30); pcb(0x58, 0)
pcb(0x5e, 0xc003)                       # EN, INH, ALT, CONT
delay(2500)
pcb(0x5e, 0x4000)
marker(6)                               # bench drops TMR IN1
pcb(0x5a, 0xffff); pcb(0x58, 0); pcb(0x5e, 0xc000)
delay(300)
pcb_read(0x58); a.mov_rr('bx', 'ax')
delay(300)
pcb_read(0x58); a.alu_rr('cmp', 'ax', 'bx'); a.jcc('z', 'gate_ok')
a.mov_r16('ax', 41); a.jmp_near('fail'); a.label('gate_ok')
marker(7)                               # bench raises TMR IN1
delay(300)
pcb_read(0x58); a.alu_rr('cmp', 'ax', 'bx'); a.jcc('nz', 'gate2_ok')
a.mov_r16('ax', 42); a.jmp_near('fail'); a.label('gate2_ok')
pcb(0x5e, 0x4000)

# PH5: DMA.
marker(8)
a.mov_r16('di', 0x2000); a.mov_r16('cx', 8); a.mov_r16('ax', 0x1234)
a.label('fill'); a.stosw(); a.alu_ax_imm('add', 0x0101); a.loop('fill')
a.sti()
pcb(0xc0, 0x2000); pcb(0xc2, 0); pcb(0xc4, 0x3000); pcb(0xc6, 0); pcb(0xc8, 8)
pcb(0xca, 0xb707)                       # M->M, inc/inc, stop at TC, INT, word, start
wait_mem_ge(0x41e, 1, 20000, 50)
pcb_read(0xca); a.alu_ax_imm('and', 2); fail_if_ne_ax(0, 51)
pcb_read(0xc8); fail_if_ne_ax(0, 52)
a.mov_r16('si', 0x2000); a.mov_r16('di', 0x3000); a.mov_r16('cx', 4); a.repe_cmpsw()
a.jcc('z', 'dma0_ok'); a.mov_r16('ax', 53); a.jmp_near('fail'); a.label('dma0_ok')
marker(9)                               # bench holds DRQ1 low
pcb(0xd0, 0x0300); pcb(0xd2, 0); pcb(0xd4, 0x3100); pcb(0xd6, 0); pcb(0xd8, 4)
pcb(0xda, 0xa246)                       # I/O->M byte, source-synchronised on DRQ1, start
delay(600)
check_mem(0x3100, 0, 54)                # nothing may move while DRQ1 is low
marker(10)                              # bench raises DRQ1
delay(3000)
a.mov_al_mem(0x3100); a.cmp_al_imm(0x5a)
a.jcc('z', 'dma1_ok'); a.mov_r16('ax', 55); a.jmp_near('fail'); a.label('dma1_ok')
pcb_read(0xd8); fail_if_ne_ax(0, 56)
a.cli()

# PH6: interrupt controller (master mode).
marker(11)
pcb(0x38, 0x0002); pcb(0x3a, 0x0001)    # INT0 priority 2, INT1 priority 1, edge, unmasked
a.sti()
marker(12)                              # bench raises INT0 and INT1 together
wait_mem_ge(0x424, 2, 20000, 60)
check_mem(0x426, 2, 61); check_mem(0x428, 1, 62)
marker(13)                              # bench pulses NMI
wait_mem_ge(0x418, 1, 20000, 63)
pcb_read(0x30); a.alu_ax_imm('and', 0x8000); fail_if_ne_ax(0x8000, 64)
pcb(0x30, 0x0000)
marker(14)
pcb(0x38, 0x0021)                       # INT0 cascade, no SFNM
marker(0x15)                            # bench raises INT0
wait_mem_ge(0x42a, 2, 30000, 65)        # two cascade interrupts, one at a time
check_mem(0x42c, 1, 66)
a.mov_mem_imm16(0x42a, 0); a.mov_mem_imm16(0x42c, 0); a.mov_mem_imm16(0x42e, 0)
pcb(0x38, 0x0061)                       # INT0 cascade + SFNM: same-priority nesting allowed
marker(0x17)
wait_mem_ge(0x42a, 2, 30000, 67)
check_mem(0x42c, 2, 68)
a.cli()

# PH7: LOCK#, HOLD/HLDA and external ready.
marker(0x18)
a.mov_r16('ax', 0x1234); a.lock(); a.xchg_mem_ax(0x0500)
marker(0x19)                            # bench asserts HOLD
delay(2500)
marker(0x1a)
for _ in range(3):
    a.mov_ax_mem(0x5000)               # external ready stretched by the bench
marker(0x1b)

# PH8: iRMX 86 slave mode.
pcb(0xfe, 0x60ff)                       # SLAVE/MASTER=1; PCB stays at I/O FF00h
pcb(0x20, 0x0040)                       # INTVEC
pcb(0x28, 0x0000)
pcb(0x52, 30); pcb(0x50, 0)
pcb(0x56, 0xe001)                       # timer 0: INT, continuous
marker(0x1c)                            # bench acts as the master 8259A
delay(4000)
pcb_read(0x2c); a.mov_mem_ax(0x430)
marker(0x1d)

a.mov_mem_imm16(0x400, 0x1860)
a.hlt()
a.label('fail')
a.mov_mem_ax(0x402); a.mov_mem_imm16(0x400, 0xdead); a.hlt()

isr('h_nmi', 0x418, eoi=False)
isr('h_dma0', 0x41e)
isr('h_t2', 0x412)
a.label('h_bound'); a.push('ax'); a.mov_ax_mem(0x410); a.inc('ax'); a.mov_mem_ax(0x410); a.pop('ax'); a.iret()
a.label('h_ud'); a.push('ax'); a.mov_ax_mem(0x41c); a.inc('ax'); a.mov_mem_ax(0x41c); a.pop('ax'); a.iret()
a.label('h_int0')
a.push('ax'); a.push('dx')
a.mov_ax_mem(0x424); a.inc('ax'); a.mov_mem_ax(0x424); a.mov_mem_ax(0x426)
a.mov_r16('dx', PCB | 0x22); a.mov_r16('ax', 0x8000); a.out_dx_ax()
a.pop('dx'); a.pop('ax'); a.iret()
a.label('h_int1')
a.push('ax'); a.push('dx')
a.mov_ax_mem(0x424); a.inc('ax'); a.mov_mem_ax(0x424); a.mov_mem_ax(0x428)
a.mov_r16('dx', PCB | 0x22); a.mov_r16('ax', 0x8000); a.out_dx_ax()
a.pop('dx'); a.pop('ax'); a.iret()
# Cascade handler: depth/max-depth accounting, optional nested edge via marker.
a.label('h_casc')
a.push('ax'); a.push('cx'); a.push('dx')
a.mov_ax_mem(0x42e); a.inc('ax'); a.mov_mem_ax(0x42e)      # depth
a.mov_r16_mem('dx', 0x42c); a.alu_rr('cmp', 'ax', 'dx'); a.jcc('be', 'c_nomax'); a.mov_mem_ax(0x42c)
a.label('c_nomax')
a.mov_ax_mem(0x42a); a.inc('ax'); a.mov_mem_ax(0x42a)
a.alu_ax_imm('cmp', 1); a.jcc('nz', 'c_body')
a.sti(); a.mov_r8('al', 0x16); a.out_imm8_al(0xe0)
a.label('c_body')
a.mov_r16('cx', 600); a.label('c_wait'); a.nop(); a.loop('c_wait')
a.cli()
a.mov_ax_mem(0x42e); a.dec('ax'); a.mov_mem_ax(0x42e)
a.mov_r16('dx', PCB | 0x22); a.mov_r16('ax', 0x8000); a.out_dx_ax()
a.pop('dx'); a.pop('cx'); a.pop('ax'); a.iret()

a.pad_to(0xff0)
a.jmp_far(0xff00, 0)
a.pad_to(0x1000)
image = a.assemble()
if len(image) != 0x1000:
    raise SystemExit('ROM image must be exactly 4 KiB')
OUT.write_bytes(image)
print(f'wrote {OUT} ({len(image)} bytes, {len(a.labels)} labels)')
