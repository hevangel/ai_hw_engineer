#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Run a DOS .COM utility on an 8086 (unicorn) and log every I/O port access.
usage: trace_io.py PROG.COM [args...] [--rom10 1CE] [--rom40 32] [--inval PORT=VAL ...]
The card is not modelled: IN returns --inval (default FF). Reads of C000:0010 give the ATI register base.
"""
import argparse,sys
from unicorn import *
from unicorn.x86_const import *
ap=argparse.ArgumentParser(); ap.add_argument('prog'); ap.add_argument('cmd',nargs='*')
ap.add_argument('--rom10',default='1CE'); ap.add_argument('--rom40',default='32')
ap.add_argument('--inval',action='append',default=[]); ap.add_argument('--max',type=int,default=3_000_000)
ap.add_argument('--keys',default='\r'); a=ap.parse_args()
PSP=0x1000
mu=Uc(UC_ARCH_X86,UC_MODE_16); mu.mem_map(0,0x100000)
inv={int(k,16):int(v,16) for k,v in (s.split('=') for s in a.inval)}
# ROM image
rom=bytearray(0x8000); rom[0:2]=b'\x55\xaa'; rom[2]=0x40
rom[0x10:0x12]=int(a.rom10,16).to_bytes(2,'little'); rom[0x31:0x3a]=b'761295520'
rom[0x40:0x42]=a.rom40.encode(); rom[0x42]=0x00; rom[0x43]=ord('2')
mu.mem_write(0xC0000,bytes(rom)); mu.mem_write(0xFFFFE,b'\xff')
mu.mem_write(0x449,b'\x03'); mu.mem_write(0x44a,(80).to_bytes(2,'little')); mu.mem_write(0x463,(0x3d4).to_bytes(2,'little'))
mu.mem_write(0x410,(0x20).to_bytes(2,'little'))
log=[]; shadow={}; t=[0.0]
def pc(): return '%04x:%04x'%(mu.reg_read(UC_X86_REG_CS),mu.reg_read(UC_X86_REG_IP))
def on_in(mu,port,size,_):
    if port in (0x3da,0x3ba):
        t[0]+=10; per=16667; ph=t[0]%per; v=(0x08 if ph<per*16/262 else 0)|(1 if (ph<per*16/262 or t[0]%63.5<12) else 0)
        v|=0xf4 if port==0x3da else 0
        return v
    v=inv.get(port,shadow.get(port,0xff))
    log.append(f'IN  {port:04x} -> {v:02x}  @{pc()}'); return v
def on_out(mu,port,size,val,_):
    for i in range(size):
        p=port+i; v=(val>>(8*i))&0xff; shadow[p]=v
        log.append(f'OUT {p:04x} <- {v:02x}  @{pc()}')
mu.hook_add(UC_HOOK_INSN,on_in,None,1,0,UC_X86_INS_IN)
mu.hook_add(UC_HOOK_INSN,on_out,None,1,0,UC_X86_INS_OUT)
keys=list(a.keys.encode().decode('unicode_escape').encode()); con=[]
class Stop(Exception): pass
def R(r): return mu.reg_read(r)
def W(r,v): mu.reg_write(r,v&0xffff)
def setal(v): W(UC_X86_REG_AX,(R(UC_X86_REG_AX)&0xff00)|(v&0xff))
bda=lambda off,sz=1:int.from_bytes(mu.mem_read(0x400+off,sz),'little')
def on_int(mu,n,_):
    ah=R(UC_X86_REG_AX)>>8
    if n==0x21:
        if ah in(2,6) and ah==2: con.append(chr(R(UC_X86_REG_DX)&0xff))
        elif ah==6: setal(0)
        elif ah in(1,7,8): setal(keys.pop(0) if keys else 0x1b); 
        elif ah==9:
            ad=(R(UC_X86_REG_DS)<<4)+R(UC_X86_REG_DX); con.append(bytes(mu.mem_read(ad,600)).split(b'$')[0].decode('latin1'))
        elif ah==0x40:
            ad=(R(UC_X86_REG_DS)<<4)+R(UC_X86_REG_DX); c=R(UC_X86_REG_CX); con.append(bytes(mu.mem_read(ad,c)).decode('latin1')); W(UC_X86_REG_AX,c)
        elif ah==0x30: W(UC_X86_REG_AX,0x0005)
        elif ah==0x35:
            nn=R(UC_X86_REG_AX)&0xff; v=bytes(mu.mem_read(nn*4,4)); W(UC_X86_REG_BX,int.from_bytes(v[:2],'little')); W(UC_X86_REG_ES,int.from_bytes(v[2:],'little'))
        elif ah==0x25:
            nn=R(UC_X86_REG_AX)&0xff; mu.mem_write(nn*4,R(UC_X86_REG_DX).to_bytes(2,'little')+R(UC_X86_REG_DS).to_bytes(2,'little'))
        elif ah==0x0b: setal(0xff if keys else 0)
        elif ah in(0x4c,0,0x31): raise Stop(f'exit int21 ah={ah:02x}')
        else: log.append(f'-- int21 ah={ah:02x} ignored @{pc()}')
    elif n==0x10:
        al=R(UC_X86_REG_AX)&0xff; bx=R(UC_X86_REG_BX); cx=R(UC_X86_REG_CX); dx=R(UC_X86_REG_DX)
        log.append(f'-- INT10 ax={ah:02x}{al:02x} bx={bx:04x} cx={cx:04x} dx={dx:04x} @{pc()}')
        if ah==0x0f: W(UC_X86_REG_AX,(80<<8)|3); W(UC_X86_REG_BX,0)
        elif ah==0x12 and (bx&0xff)==0x10: W(UC_X86_REG_BX,0x0003); W(UC_X86_REG_CX,0x0009)
        elif ah==0x03: W(UC_X86_REG_DX,0); W(UC_X86_REG_CX,0x0607)
    elif n==0x16:
        if ah in(0,0x10): W(UC_X86_REG_AX,keys.pop(0) if keys else 0x011b)
        else: f=R(UC_X86_REG_FLAGS); W(UC_X86_REG_FLAGS,f|0x40)
    elif n==0x1a: W(UC_X86_REG_CX,0); W(UC_X86_REG_DX,int(t[0]/55000)&0xffff); setal(0); t[0]+=100
    elif n==0x20: raise Stop('int20')
    else: log.append(f'-- int{n:02x} ah={ah:02x} ignored @{pc()}')
mu.hook_add(UC_HOOK_INTR,on_int)
prog=open(a.prog,'rb').read(); base=PSP<<4
mu.mem_write(base,b'\xcd\x20'); tail=(' '+' '.join(a.cmd)).encode() if a.cmd else b''
mu.mem_write(base+0x80,bytes([len(tail)])+tail+b'\r'); mu.mem_write(base+2,(0xa000).to_bytes(2,'little'))
mu.mem_write(base+0x100,prog)
for r in(UC_X86_REG_CS,UC_X86_REG_DS,UC_X86_REG_ES,UC_X86_REG_SS): mu.reg_write(r,PSP)
mu.reg_write(UC_X86_REG_SP,0xfffe); mu.mem_write(base+0xfffe,b'\0\0')
why='insn limit'
try: mu.emu_start(base+0x100,0xfffff,count=a.max)
except Stop as e: why=str(e)
except UcError as e: why=f'cpu error {e} @{pc()}'
print('\n'.join(log)); print('STOP:',why); print('CONSOLE:',''.join(con).replace('\r','')[:600])
