# Planted faults of step 5a. Usage: see README.md in this folder
import sys,os,shutil,subprocess,re
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
U='ucode/k6.py'; Q='src/k6_useq.sv'; Y='src/k6_sys.sv'; H='src/k6_sched.sv'; L='src/k6_lsu.sv'; M='src/k6_mem.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'
M7=[
('unchanged',H,'module k6_sched','module k6_sched'),
('u_from',H,"u_from     = kill && exc ? q[5] : q[4];","u_from     = q[4];"),
('passed',H,"restart    = (wrong && (!q[4].emc || passed))","restart    = (wrong && !q[4].emc)"),
('npc',H,": q[4].emc ? q[4].env.npc : br_alt;",": br_alt;"),
('changing',H,"&& !mispred && !changing;","&& !mispred;"),
('br_lim',H,"n[i].fault = !br_true && br_lim;","n[i].fault = 1'b0;"),
('smc_end',H,"smc        = smc_now && ends;","smc        = smc_now;"),
('smc_keep',H,"smc_trap <= smc_now && !(kill && (exc || wrip || smc));","smc_trap <= 1'b0;"),
('own',H,"if (i < 20 && smc_trap && !own) ok = 1'b0;",""),
('quiet',H,"&& (quiet || e[i].op[35:30] != {R_WRSR[5:1], 1'b1} || !e[i].op[29])",""),
('stopped_ends',H,"(q[5].last && !stopped)","q[5].last"),
('count_u',H,": ends ? q[5].count : 2'd0;",": q[5].count;"),
('ret',Q,"u.act == A_SRET ? env.ret : u.next","u.next"),
('sub_lock',Q,"if (o[35:32] == M_LDST && env.lock) o[35:32] = M_LDSTL;",""),
('sub_seg',Q,"if (o[29:28] == 2'b11) o[29:26] = env.seg;","if (o[29:28] == 2'b11) o[29:26] = 4'd3;"),
('sub_a',Q,"2'd0: o[25:24] = a;","2'd0: o[25:24] = B4;"),
('ldkd',Q,"if (o[32] && env.d32)","if (1'b0)"),
('fpc',Y,"fpc <= exc_pc;","fpc <= fpc;"),
('stk',Y,"F_STK:   fid <= 17'h2c;","F_STK:   fid <= 17'h2d;"),
('lgdtl',Y,"SR_IDTL: idtl <= wdata[15:0];","SR_IDTL: idtl <= '1;"),
('realbase',Y,"{12'd0, wdata[15:0], 4'd0}","{12'd0, wdata[15:0], 4'd0} & 32'hfffff"[:0]+"{16'd0, wdata[11:0], 4'd0}"),
('cr0_et',Y,"wdata[5], 1'b1, wdata[3:0]","wdata[5], wdata[4:0]"),
('lim_size',L,"(code ? 33'd0 : (33'd1 << sz) - 33'd1)","33'd0"),
('lim_wrap',L,"e <= {1'b0, s.limit};","e[31:0] <= s.limit;"),
('kind_ss',L,"n == SS ? F_STK : F_SEG","F_SEG"),
('kind_lim',L,"code ? F_LIM : n","n"),
('two_ld',M,"crosses(be) && !cache","1'b0"),
('two_st',M,"job == J_STORE && crosses(s_be)","1'b0"),
('two_low',M,"hi ? low : r.data[31:0]","r.data[31:0]"),
('two_scyc',M,"p.scyc  = job == J_LOAD && lk && (split || two);","p.scyc  = job == J_LOAD && lk && split;"),
('two_scyc_w',M,"p.scyc = held && (split || two);","p.scyc = held && split;"),
('two_more',M,"owed == 2'd1 && (hi || !two)","owed == 2'd1"),
('owed_half',M,"if (!half && !hi) owed","if (!hi) owed"),
('dec_lim',D,"if (limited) exc = X_LIM;\n            else if (fetch_fault) exc = X_FETCH;\n        end else if (pfx","if (fetch_fault) exc = X_FETCH;\n        end else if (pfx"),
#('stuck',D,"else if (ready && exc != X_NONE) stuck <= 1'b1;",""),
('t6_str',D,"ops[2] = limm(T6, ipc);","ops[2] = limm(T6, pc);"),
('u_int_lim',U,"r.add(T9, T3, const(3), 4)\nr.sub(T0, T8, T9, 4, E)","r.sub(T0, T8, T3, 4, E)"),
('u_int_if',U,"r.li(T4, ~(IF | TF | RF | AC))","r.li(T4, ~(TF | RF | AC))"),
('u_double',U,"r.handler(\"shutdown\", alternate=True)\nr.k(T3, 8)","r.k(T3, 8)"),
('u_lmsw',U,"r.and_(T9, T9, const(-15), 4)","r.and_(T9, T9, const(-16), 4)"),
('u_cda_ins',U,"    r.cda(ES, DI, sz=sz)                                            # before the port is read\n",""),
('u_out_sync',U,"        r.st(AX, MS, T3, sz=sz)\n        r.wrsr(SYNC, T0) ","        r.st(AX, MS, T3, sz=sz)\n        "),
#('u_order',U,"    step(SI)\n    step(DI)\n\n\ndef stos","    step(DI)\n    step(SI)\n\n\ndef stos"),
('u_mov_rm8',U,"        r.and_(T9, T9, T3, 4)\n        r.wrsr(limit","        r.wrsr(limit"),
('u_nw',U,"r.and_(T9, T9, const(3), 4)\nr.sub(T0, T9, const(1), 4, E)\nr.br(ZERO, \"gp\")\n",""),
('u_popf',U,"0x247700 if wide","0x3c7700 if wide"),
('u_iret_vm',U,"set_flags(T11, 0x257700","set_flags(T11, 0x377700"),
('u_far_sp',U,"r.mov(SP, T4, S)\nr.reg(WRDR, T0, T0, T8, 2, ext=CS)\nr.wrip(T3)\nr.end()\nfor op, ext, to","r.mov(SP, T4, 4)\nr.reg(WRDR, T0, T0, T8, 2, ext=CS)\nr.wrip(T3)\nr.end()\nfor op, ext, to"),
('u_idiv_min',U,"        r.xor(T14, T8, T11, sz)\n        sign(T14)\n        r.br(CARRY, \"divide_error\")\n",""),
('u_cmpx_w',U,"    r.st(T9, OS, T6, sz=sz)\n    r.movcc(XZ, AX, T8, AX, sz)","    r.movcc(XZ, AX, T8, AX, sz)\n    r.st(T9, OS, T6, sz=sz)"),
('u_cmpx8b',U,"r.cdaf(OS, T6, 4, sz=4, asz=4)\n",""),
('u_wbinvd',U,"if back:\n        r.st(T0, MS, T3, 3, sz=1)","if 0:\n        r.st(T0, MS, T3, 3, sz=1)"),
('u_loop_cx',U,"r.cia(T3)\nr.mov(CX, T4, A)","r.mov(CX, T4, A)\nr.cia(T3)"),
('u_call_cia',U,"    r.cia(T3)\n    push(T7)","    push(T7)"),
('u_enter_up',U,"    r.mov(T3, SP, 4)                                                # the frame: with the upper half of ESP\n",""),
]
names=sys.argv[1:]
if names: M7=[m for m in M7 if m[0] in names]
if os.environ.get('SKIP'): M7=[m for m in M7 if m[0] not in os.environ['SKIP'].split()]
def run(m):
    n,f,a,b=m; d=f'{S}/mut7/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(x,d+'/'+x)
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    sh=lambda c,t=600: subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    if f==U:
        r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode: return n,'ASSEMBLER '+r.stderr.strip().split('\n')[-1][:100]
    if sh('verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 -y src --Mdir work/core --top-module tb_core src/k6_pkg.sv tb/tb_core.sv tb/core.cpp > work/b.log 2>&1').returncode: return n,'BUILD'
    res='MISSED'
    for name,c in (('sys','tb/test_sys.py work/core/Vtb_core'),('vector','tb/test_core.py work/core/Vtb_core 1 200 vector'),('real','tb/test_real.py work/core/Vtb_core 1 80'),('smc','tb/test_core.py work/core/Vtb_core 1 200 smc'),('rules','tb/test_core.py work/core/Vtb_core 1 60 rules'),('vector2','tb/test_core.py work/core/Vtb_core 2 600 vector'),('real2','tb/test_real.py work/core/Vtb_core 2 160')):
        try: r=sh('python3 '+c,150)
        except subprocess.TimeoutExpired: res='found: %s timeout'%name; break
        if r.returncode:
            o=[l for l in r.stdout.split('\n') if l]; res='found: %s: %s'%(name,(o[0] if o else r.stderr[-100:])[:110]); break
    shutil.rmtree(d,ignore_errors=True)
    return n,res
with ThreadPoolExecutor(4) as ex:
    for r in ex.map(run,M7): print(*r,flush=True)
print('END')
