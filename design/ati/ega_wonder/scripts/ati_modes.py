#!/usr/bin/env python3
"""Set each BIOS mode with ROM v4.03 (rom_run.py) and print the final ATI 2C8h/2C9h register values.
usage: ati_modes.py ROM.bin [DIPS] [MODE ...]"""
import os,subprocess,sys,re,collections
PY=sys.executable
HERE=os.path.dirname(os.path.abspath(__file__))
def run(modes,dips='9',extra=()):
    args=[PY,os.path.join(HERE,'rom_run.py'),ROM,'--dips',dips]+sum([['--mode',m] for m in modes],[])+list(extra)
    out=subprocess.run(args,capture_output=True,text=True)
    return out.stdout.splitlines(),out.stderr
def ati_final(lines,tag):
    st={}; seq=[]
    for l in lines:
        p=l.split(None,3)
        if len(p)<4 or not l.startswith(tag+' '): continue
        rest=l[len(tag)+1:].split()
        if rest[0]=='DAT' and rest[1]=='712':
            i,v=int(rest[2].strip('(,')),int(rest[3].strip(')'))
            st[i]=v; seq.append((i,v))
    return st,seq
ROM=sys.argv[1]
modes=sys.argv[3:] if len(sys.argv)>3 else ['0','1','2','3','4','5','6','7','d','e','f','10']
dips=sys.argv[2] if len(sys.argv)>2 else '9'
lines,err=run(modes,dips)
print(err.strip().replace('\n',' | ')[:400])
init,_=ati_final(lines,'init')
print('init state:',' '.join(f'{k:02X}={v:02X}' for k,v in sorted(init.items())))
for m in modes:
    st,seq=ati_final(lines,'mode '+m)
    print(f'mode {m:>2}:',' '.join(f'{k:02X}={v:02X}' for k,v in sorted(st.items())))
