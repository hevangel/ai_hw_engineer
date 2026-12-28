# trace_task.py SEED INDEX: one program of test_tasks.py on the core and in QEMU, with its instructions
import sys,os,tempfile
seed,i=int(sys.argv[1]),int(sys.argv[2])
sys.argv=['x','work/core/Vtb_core']; sys.path.insert(0,'tb')
import test_levels as T, test_tasks
from test_core import simulate
import capstone
p=test_tasks.Tasks(seed*1000003+i)
w=tempfile.mkdtemp(); open(w+'/bios','wb').write(T.BIOS)
mem,code=T.qemu(w,0,p.m)
r=T.run_k6([T.text(p.m,0x40 if i%3==0 else 0,i)])
big=1
vb=0
for l in r[0]:
    if l[0]=='k': vb=int(l[3],16)*16 if int(l[1],16)&0x20000 else 0
    if l[0]=='c':
        a=int(l[2],16)+vb
        pass
        t=[]
        for m in (capstone.CS_MODE_32,capstone.CS_MODE_16):
            d=next(capstone.Cs(capstone.CS_ARCH_X86,m).disasm(bytes(p.m[a:a+15]),a,1),None); t.append(d and d.mnemonic+' '+d.op_str)
        print('c',a and hex(a),t[0],' / ',t[1],' | ','f='+l[3],' '.join(l[4:]))
    elif l[0]!='m': print(' '.join(l))
print('level',p.first,'qemu',code,T.compare(p.m,T.linear(r[0]),mem,code,p.all_conforming(),p.extends))
def d(m,a,n): return ' '.join('%x'%int.from_bytes(m[x:x+4],'little') for x in range(a,a+n,4))
print('GDT',[g.hex() for g in p.gdt]); print('LDT',[g.hex() for g in p.ldt]); print('tss',p.wide_tss,hex(p.tss_limit),d(p.m,T.TSS_,28))

import subprocess
open(w+'/r','wb').write(bytes(p.m)+bytes((1<<20)-len(p.m)))
subprocess.run(["qemu-system-i386","-M","isapc,memory-backend=m","-cpu","pentium","-accel","tcg","-m","1M","-object","memory-backend-file,id=m,size=1M,share=on,mem-path="+w+"/r","-bios",w+"/bios","-nodefaults","-display","none","-no-reboot","-device","isa-debug-exit,iobase=0xf4,iosize=1","-d","int,exec,nochain","-singlestep","-D",w+"/log"],capture_output=True,timeout=9)
import re; print("IDT",{n:p.m[0x1800+8*n:0x1808+8*n].hex() for n in (8,10,11,12,13,14)}); print("IMG",[t[:0x68].hex() for t in p.images])
print('QEMU'); last=None
for l in open(w+"/log"):
    m=re.match(r"\s*\d+: v=.*",l)
    if m: print(l.strip()[:150])
    m=re.search(r"\[[0-9a-f]+/([0-9a-f]+)/",l)
    if m and int(m[1],16)>=0xa000 and int(m[1],16)<0xffff0000: print('  at',m[1])

