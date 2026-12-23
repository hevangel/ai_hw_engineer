#!/usr/bin/env python3
"""List every ROM v4.03 call to the 2C8h/2C9h helper routines with the constant index it passes.
usage: rom_sites.py ROM.bin   (static; the value column is a heuristic look-back, check by hand)"""
import sys,re,collections
from capstone import *
md=Cs(CS_ARCH_X86,CS_MODE_16)
d=open(sys.argv[1],'rb').read()
H={0x1bdc:'R',0x1c39:'R',0x1bea:'W',0x1c45:'W',0x1bf5:'W2',0x1c05:'R2',0x1c1b:'OR',0x1c2a:'AND',0x1c50:'CLR0b3',0x1c63:'0<-0B'}
# linear sweep from several starts to cover code; collect all instructions keyed by addr
ins={}
# sweep code region in chunks, resync after data
a=0x3
while a<0x5b00:
    n=0
    for x in md.disasm(d[a:0x5b00],a):
        ins[x.address]=x; a=x.address+x.size; n+=1
    a+=1
addrs=sorted(ins)
pos={k:i for i,k in enumerate(addrs)}
sites=collections.defaultdict(list)
for k in addrs:
    x=ins[k]
    if x.mnemonic=='call':
        try: t=int(x.op_str,16)
        except: continue
        if t in H:
            back=[ins[addrs[j]] for j in range(max(0,pos[k]-6),pos[k])]
            regs={}
            for y in back:
                m=re.match(r'(al|ah|ax|bx|bl|bh), (0x[0-9a-f]+|\d+)$',y.op_str)
                if y.mnemonic=='mov' and m: regs[m.group(1)]=int(m.group(2),0)
            if 'ax' in regs: regs['al']=regs['ax']&0xff; regs['ah']=regs['ax']>>8
            kind=H[t]
            if kind=='W': idx=regs.get('ah'); val=regs.get('al')
            elif kind in('OR','AND'): idx=regs.get('al'); val=regs.get('ah')
            elif kind=='W2': idx=regs.get('al'); val=regs.get('bx')
            else: idx=regs.get('al'); val=None
            sites[idx].append((k,kind,val,' ; '.join(f'{y.mnemonic} {y.op_str}' for y in back[-3:])))
for idx in sorted(sites,key=lambda v:(v is None,v or 0)):
    print(f'== index {idx if idx is None else "%02X"%idx}: {len(sites[idx])} sites')
    for k,kind,val,ctx in sites[idx][:14]:
        print(f'   {k:04x} {kind:6} val={val if val is None else hex(val)}   | {ctx}')
