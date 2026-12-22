#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Run the ATI EGA Wonder v4.03 video BIOS on an 8086 (unicorn) with a register-shadow card stub; log port writes.
usage: rom_run.py ROM.bin [--mode N ...] [--dips HEX] [--ro IDX=VAL ...] [--verbose]
The stub returns written values for indexed registers and toggles 3DAh/3C2h status. It does not model the card,
3C2h bit 4 returns the DIP switch selected by 3C2h bits 2-3 (IBM EGA convention); --dips 9 gives
BIOS mode 3 on an enhanced colour display. --ro holds an ATI index at a fixed read value.
--verbose prints every executed ROM instruction during the mode sets to stderr."""
import argparse,sys
from unicorn import *
from unicorn.x86_const import *
ap=argparse.ArgumentParser(); ap.add_argument('rom'); ap.add_argument('--mode',action='append',default=[])
ap.add_argument('--dips',default='06'); ap.add_argument('--max',type=int,default=5_000_000)
ap.add_argument('--verbose',action='store_true'); ap.add_argument('--ati',action='append',default=[]); ap.add_argument('--ro',action='append',default=[]); a=ap.parse_args()
mu=Uc(UC_ARCH_X86,UC_MODE_16); mu.mem_map(0,0x100000)
rom=open(a.rom,'rb').read(); mu.mem_write(0xC0000,rom)
import collections
hist=collections.deque(maxlen=40)
def on_code(mu,addr,size,_):
    if 0xc0000<=addr<0xd0000 or addr<0x1000 or addr>=0xf0000: hist.append((addr,bytes(mu.mem_read(addr,size)).hex()))
log=[]; sh={}; idx={'3c4':0,'3ce':0,'3d4':0,'3b4':0,'2c8':0}; ff=[0]; t=[0]; cur=['init']
vals={}   # (base,idx)->val
RO={int(k,16):int(v,16) for k,v in (x.split('=') for x in a.ro)}
for kv in a.ati:
    k,v=kv.split('='); vals[(0x2c8,int(k,16))]=int(v,16)
ATI=0x2c8
def pc(): return '%04x:%04x'%(mu.reg_read(UC_X86_REG_CS),mu.reg_read(UC_X86_REG_IP))
def on_out(mu,port,size,val,_):
    for i in range(size):
        p=port+i; v=(val>>(8*i))&0xff
        if p in(0x3c4,0x3ce,0x3d4,0x3b4,ATI): idx[f'{p:x}']=v; log.append((cur[0],'IDX',p,v,pc()))
        elif p in(0x3c5,0x3cf,0x3d5,0x3b5,ATI+1):
            b=p-1; vals[(b,idx[f'{b:x}'])]=v; log.append((cur[0],'DAT',b,(idx[f'{b:x}'],v),pc()))
        elif p==0x3c0:
            if ff[0]==0: idx['3c0']=v&0x3f; log.append((cur[0],'ATTR_IDX',p,v,pc()))
            else: vals[(0x3c0,idx['3c0'])]=v; log.append((cur[0],'ATTR',p,(idx['3c0'],v),pc()))
            ff[0]^=1
        else:
            sh[p]=v; log.append((cur[0],'OUT',p,v,pc()))
def on_in(mu,port,size,_):
    t[0]+=1
    if port in(0x3da,0x3ba):
        ff[0]=0; ph=t[0]%64; return (0x09 if ph<8 else 0)|(0x01 if ph<16 else 0) 
    if port==0x3c2:
        ph=t[0]%64; sel=(sh.get(0x3c2,0)>>2)&3   # IBM EGA: 3C2 bits 2-3 select a switch
        sw=(int(a.dips,16)>>sel)&1                # bit set = switch OFF (open)
        return (0x80 if ph<8 else 0)|(0x10 if sw else 0)|0x60
    if port==ATI+1 and idx['2c8'] in RO: return RO[idx['2c8']]
    for b in (0x3c4,0x3ce,0x3d4,0x3b4,ATI):
        if port==b+1: return vals.get((b,idx[f'{b:x}']),0)
    if port==0x3c1: return vals.get((0x3c0,idx.get('3c0',0)),0)
    return sh.get(port,0)
mu.hook_add(UC_HOOK_INSN,on_in,None,1,0,UC_X86_INS_IN)
mu.hook_add(UC_HOOK_INSN,on_out,None,1,0,UC_X86_INS_OUT)
class Stop(Exception): pass
def R(r): return mu.reg_read(r)
def W(r,v): mu.reg_write(r,v&0xffff)
def on_int(mu,n,_):
    ip=R(UC_X86_REG_IP); cs=R(UC_X86_REG_CS); fl=R(UC_X86_REG_FLAGS); sp=R(UC_X86_REG_SP); ss=R(UC_X86_REG_SS)
    # real-mode int dispatch through IVT
    if n==0x15 or n==0x11 or n==0x12 or n==0x16 or n==0x1a or n==0x13:
        # tiny BIOS stub
        ah=R(UC_X86_REG_AX)>>8
        if n==0x11: W(UC_X86_REG_AX,0x0021)
        elif n==0x12: W(UC_X86_REG_AX,640)
        return
    vec=int.from_bytes(mu.mem_read(n*4,4),'little'); nip,ncs=vec&0xffff,vec>>16
    if ncs==0 and nip==0: log.append((cur[0],'NOVEC',n,0,pc())); return
    sp=(sp-6)&0xffff; base=ss<<4
    mu.mem_write(base+sp,ip.to_bytes(2,'little')+cs.to_bytes(2,'little')+(fl&~0x200).to_bytes(2,'little'))
    W(UC_X86_REG_SP,sp); W(UC_X86_REG_CS,ncs); W(UC_X86_REG_IP,nip)
mu.hook_add(UC_HOOK_INTR,on_int)
if a.verbose: mu.hook_add(UC_HOOK_CODE,on_code)
mu.mem_write(0x7e00,b'\xcf'); mu.mem_write(0,(0x7e00).to_bytes(4,'little')*256)
# BDA
def bw(addr,b): mu.mem_write(addr,bytes(b))
bw(0x410,[0x20,0x00]); bw(0x449,[3]); bw(0x44a,[80,0]); bw(0x463,[0xd4,0x03]); bw(0x475,[0])
bw(0x487,[0x60]); bw(0x488,[int(a.dips,16)&0xf]); bw(0x40e,[0,0])
mu.mem_write(0xF0000,b'\xcf'*0xFFF0); bw(0xFFFFE,[0xfc])
# stack/stub code at 0000:7C00 : call far C000:0003 ; hlt
mu.mem_write(0x7c00,bytes([0x9a,0x03,0x00,0x00,0xc0,0xf4]))
mu.reg_write(UC_X86_REG_CS,0); mu.reg_write(UC_X86_REG_SS,0); mu.reg_write(UC_X86_REG_SP,0x7000); mu.reg_write(UC_X86_REG_DS,0x40); mu.reg_write(UC_X86_REG_ES,0)
why=''
try: mu.emu_start(0x7c00,0x7c05,count=a.max)
except UcError as e: why=f'init error {e} @{pc()}'
if a.verbose: print('\n'.join('%05x %s'%h for h in hist),file=sys.stderr)
print('BDA after init: 410=%02x 449=%02x 463=%04x 487=%02x 488=%02x 489=%02x'%(*mu.mem_read(0x410,1),*mu.mem_read(0x449,1),int.from_bytes(mu.mem_read(0x463,2),'little'),*mu.mem_read(0x487,3)),file=sys.stderr)
print('init done:',why or 'ok','; log entries',len(log),file=sys.stderr)
init_n=len(log)
from capstone import *
_md=Cs(CS_ARCH_X86,CS_MODE_16)
def tr(mu,addr,size,_):
    if 0xc0000<=addr<0xd0000:
        b=bytes(mu.mem_read(addr,size)); i=list(_md.disasm(b,addr&0xffff))
        print('%04x %-14s %s'%(addr&0xffff,b.hex(),(i[0].mnemonic+' '+i[0].op_str) if i else '?'),file=sys.stderr)
for m in a.mode:
    cur[0]=f'mode {m}'; n0=len(log)
    if a.verbose: mu.hook_add(UC_HOOK_CODE,tr)
    mode=int(m,16)
    mu.mem_write(0x7d00,bytes([0xb8,mode,0x00,0xcd,0x10,0xf4]))
    W(UC_X86_REG_SP,0x7000)
    try: mu.emu_start(0x7d00,0x7d05,count=a.max)
    except UcError as e: print(f'mode {m}: error {e} @{pc()}',file=sys.stderr)
    print(f'mode {m}: {len(log)-n0} events',file=sys.stderr)
for e in log: print(*e)
