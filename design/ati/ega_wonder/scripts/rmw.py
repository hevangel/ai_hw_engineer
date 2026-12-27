import subprocess,re,sys
PY=sys.executable
def run(prog,args,rd,extra=()):
    o=subprocess.run([PY,__import__('os').path.join(__import__('os').path.dirname(__file__),'trace_io.py'),prog,*args,'--inval',f'1cf={rd:02x}',*extra],capture_output=True,text=True).stdout
    idx=None; seq=[]
    for l in o.splitlines():
        m=re.match(r'(OUT|IN)\s+([0-9a-f]{4}) (?:<-|->) ([0-9a-f]{2})',l)
        if not m: continue
        k,p,v=m.group(1),int(m.group(2),16),int(m.group(3),16)
        if p==0x1ce and k=='OUT': idx=v
        elif p==0x1cf: seq.append((k,idx,v))
        elif p not in(0x1ce,0x1cf): seq.append((k+'*',p,v))
    return seq,o
def summarize(prog,args,extra=()):
    a,oa=run(prog,args,0x00,extra); b,ob=run(prog,args,0xff,extra)
    out=[]
    for x,y in zip(a,b):
        if x[0]=='OUT' and y[0]=='OUT':
            if x[2]==y[2]: out.append(f'  write B?={x[1]:02X}: {x[2]:02X}  (constant)')
            else:
                setm=x[2]&y[2]; clr=~(x[2]|y[2])&0xff; keep=x[2]^y[2]
                out.append(f'  RMW idx {x[1]:02X}: set {setm:02X} clear {clr:02X} (unchanged bits {keep:02X})')
        elif x[0]=='IN': out.append(f'  read idx {x[1]:02X}')
        else: out.append(f'  {x[0]} port {x[1]:03X} {x[2]:02X}')
    return out
if __name__=='__main__':
    prog=sys.argv[1]
    for cmd in sys.argv[2:]:
        print('###',cmd); print('\n'.join(summarize(prog,cmd.split())))
