# trace_core.py SIMULATOR PART SEED COUNT INDEX: output and comparison of one program of test_core.py
import sys,re
sys.path.insert(0,'tb'); part,seed,count,index=sys.argv[2],int(sys.argv[3]),int(sys.argv[4]),int(sys.argv[5])
import test_core as t
got={}
def check(name,cases,texts,extra=""):
    r=t.simulate([texts[index]])[0][0]
    for l in r: print(' '.join(l)[:150])
    st=__import__('collections').Counter(); print(t.compare(t.Reference(),cases[index],r,st),dict(st))
t.check=check
import random
getattr(t,"test_"+part)(*( [random.Random(seed),count] if len(sys.argv)<7 else [seed,count]))
