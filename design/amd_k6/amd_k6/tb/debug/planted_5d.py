# Planted faults of step 5d. Usage: see README.md in this folder
import sys,os,shutil,subprocess,re
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
U='ucode/k6.py'; Q='src/k6_useq.sv'; Y='src/k6_sys.sv'; H='src/k6_sched.sv'; L='src/k6_lsu.sv'; M='src/k6_mem.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'
P='ucode/protected.py'
V='src/k6_events.sv'; B='src/k6_debug.sv'; E='ucode/events.py'; PI='src/k6_pins.sv'; T='src/k6.sv'; X='src/k6_chip.sv'
M7=[
('unchanged',C,'module k6_core','module k6_core'),
('new_acc',P,'        r.k(T5, 0x200)\n        r.or_(T2, T2, T5, 4)','        r.k(T5, 0)\n        r.or_(T2, T2, T5, 4)'),
('smi_in_smm',V,'smi_q && !smm','smi_q'),('init_in_smm',V,'init_q && !smm','init_q'),('nmi_mask',V,'nmi_q && !nmi_off','nmi_q'),('intr_if',V,'intr_q && intf','intr_q'),
('ran',V,'stpclk_q && !ran.v','stpclk_q'),('sti_intr',V,'{now[E_INTR], now[E_SMI]}','{now[E_SMI]}'),('sti_smi',V,'{now[E_INTR], now[E_SMI]}','{now[E_INTR]}'),
('ss',V,"if (ss.v) now = '0;",''),('shaded',V,'shaded = (ask & ~now & ~(8\'d1 << E_CODE)) != \'0;',"shaded = '0;"),
('io_first',V,"if (now[E_SMI] && io.v) kind = now[E_FLUSH] ? E_FLUSH : E_SMI;",''),('io_flush',V,'now[E_FLUSH] ? E_FLUSH : E_SMI','E_SMI'),
('iret_nmi',V,'if (iret || (cmd && wdata[EV_IRET]))','if (cmd && wdata[EV_IRET])'),('iret_nmi_pm',V,'if (iret || (cmd && wdata[EV_IRET]))','if (iret)'),
('enter_marks',V,"{ss, sh, halted, io} <= '0;\n        if (cmd)","{ss, sh, io} <= '0;\n        if (cmd)"),
('halt_marks',V,"{ss, sh} <= '0;             //","//"),('smi_marks',V,"{halted, io} <= '0;","{halted} <= '0;"),('smi_marks2',V,"{halted, io} <= '0;","{io} <= '0;"),
('smi_nmi',V,"                nmi_off     <= 1'b1;\n",''),('rsm_nmi',V,'nmi_off <= nmi_off_out;',''),('rsm_nmi2',V,'nmi_off <= nmi_off_out;',"nmi_off <= 1'b0;"),
('init_marks',V,'if (!rst_n || init_ack) begin','if (!rst_n) begin'),
('d_enable',B,'(sum & on) != 4\'d0 || stepping','sum != 4\'d0 || stepping'),('d_all',B,'wait_q[3:0] | sum;','wait_q[3:0] | (sum & on);'),
('d_mask',B,"dr[i] & ~32'(span)",'dr[i]'),('d_before',B,"acc[p].v && b - acc[p].a <= 32'(size) || ",''),('d_after',B," || acc[p].v && acc[p].a - b <= 32'(span)",''),
('d_iode',B,"rw[i] == 2'b10 && de","rw[i] == 2'b10"),('d_io',B,"rw[i] == 2'b10 && de","de"),('d_write',B,"(rw[i] == 2'b01 && p == 1)","(rw[i] == 2'b01)"),
('d_len',B,"{1'b0, len[i][1], len[i] != 2'b00}","{1'b0, len[i][1], len[i][0]}"),('d_code',B,"rw[i] == 2'b00 && pc == dr[i]","pc == dr[i]"),
('d_rf',B,"(here & on) != 4'd0 && !rf","(here & on) != 4'd0"),('d_serial1',B,'tf || stepping || on','tf || on'),('d_serial2',B," || on != 4'd0;     //",";     //"),
('d_nostep',B,"if (no_step) stepping <= 1'b0;",''),('d_exc',B,"if (exc_v) {seen, stepping} <= '0;",''),('d_hold',B,"held   <= wait_q;","held   <= '0;"),
('d_hold2',B,"held   <= wait_q;\n            wait_q <= '0;","held   <= wait_q;"),('d_drop',B,"drop ? '0 : held","held"),('d_bs',B,"if (stepping) wait_q[4] <= 1'b1;",''),
('e_dr6',E,'r.or_(T9, T9, reg, 4)','r.mov(T9, reg, 4)'),('e_gd',E,'r.k(T5, ~0x2000)','r.k(T5, -1)'),('e_bd',E,'    r.k(T8, 0x2000)\n    debug','    r.k(T8, 0)\n    debug'),
('e_gd2',E,'            bit(T8, 13, "debug_access")\n',''),('e_dr4',E,'m = n + 2 if n in (4, 5) else n','m = n'),('e_dr45',E,'bit(T8, 3, "invalid")','pass'),
('e_drpriv',E,'            privileged()\n            if n in','            if n in'),('e_hltpriv',E,'    privileged()\n    r.label("halt_cycle")','    r.label("halt_cycle")'),
('e_ackorder',E,'r.ld(T0, MS, T4, 4, sz=1)','r.ld(T0, MS, T4, 0, sz=1)'),('e_ackvec',E,'r.ld(T3, MS, T4, 0, sz=1)','r.ld(T0, MS, T4, 0, sz=1)\n    r.k(T3, 33)'),
('e_flushwb',E,'r.wrsr(CACHE, const(1))','pass'),('e_flushhalt',E,'    r.rdsr(T8, EVT)\n    bit(T8, HALTED, "halt_cycle")\n    back()\n    r.label("evt_stpclk")','    back()\n    r.label("evt_stpclk")'),
('e_stpran',E,'    done(EV_RAN)\n',''),('e_a70',E,'0x7F & ~(1 << KINDS.index("stpclk"))','0x7F'),('e_halttf',E,'1 << TF_ON | 0x7F','0x7F'),
('e_shutsmi',E,'("nmi", "init", "smi")','("nmi", "init")'),('e_shutflush',E,'("nmi", "init", "smi")','("nmi", "init", "smi", "flush")'),
('e_shutenter',E,'    cycle(0)\n    done(EV_ENTER)','    cycle(0)'),('e_still',E,'    r.label("evt_smi")\n    done(EV_STILL)','    r.label("evt_smi")'),
('e_tsd',E,'bit(T8, 2, "tsc_level")','pass'),('e_msrpriv',E,'        r.routine(op, 1)\n        privileged()','        r.routine(op, 1)'),('e_cpuidpc',E,'(0x562, 0, 0, 0x008001BF)','(0x562, 0, 0, 0x008001BE)'),
('s_paging',E,'    r.wrsr(CR0, T8)                                                 # what','    pass  # what'),('s_flags',E,'    r.or_(T8, T8, T9, 4)\n    save(T8, 0xF4)','    save(T8, 0xF4)'),
('s_halt',E,'r.reg(SLL, T8, T8, const(16), 4)','r.mov(T8, T0, 4)'),('s_df',E,'r.movcc(ZERO, T8, T3, T8, 4)','pass'),('s_out',E,'bit(T12, 0, out, on=False)','bit(T12, 0, out)'),
('s_cx',E,'        r.add(T11, T11, const(1), sz)','        pass'),('s_size',E,'bit(T12, 8, "smi_size4")','pass'),('s_mask',E,'r.li(T5, 0xFFFF000F)','r.li(T5, -1)'),
('s_env',E,'    done(EV_ENV)\n    r.li(T7','    r.li(T7'),('r_outside',E,'    bit(T8, SMM, "invalid", on=False)\n',''),('r_base',E,'    r.k(T5, 0x7FFF)\n    r.and_(T0, T6, T5, 4, E)\n    r.br(ZERO ^ 1, "shutdown")\n',''),
('r_cr4',E,'r.k(T5, ~0x5F)','r.k(T5, ~0x7F)'),('r_cr0',E,'    nonzero(T10, "shutdown")\n',''),('r_cpl',E,'    r.wrsr(CPL, T8)\n    load(T8, 0xF4)','    load(T8, 0xF4)'),
('r_ldt',E,'    r.reg(WRDL, T0, T0, T8, 4, ext=TS)\n',''),('r_cr2',E,'    r.wrsr(CR2, T8)\n    for n','    for n'),('r_slot',E,'    bit(T8, 1, "rsm_out", on=False) ','    pass '),
('r_ff',E,'    r.sub(T0, T9, T5, 4, E)\n    r.br(ZERO ^ 1, "rsm_out")\n',''),('r_eip',E,'    load(T7, 0x9C)\n    load(SI','    load(SI'),('r_drop',E,'1 << EV_RSM | 1 << EV_DROP','1 << EV_RSM'),
('r_smbase',E,'    write(SMBASE, T6)\n',''),('r_halt',E,'    bit(T14, 0, "halt_cycle")\n    r.wrip','    r.wrip'),('r_dr',E,'        load(T8, offset)\n        write(n, T8)\n    for n, offset in selectors','        load(T8, offset)\n    for n, offset in selectors'),
]
names=sys.argv[1:]
if names: M7=[m for m in M7 if m[0] in names]
if os.environ.get('SKIP'): M7=[m for m in M7 if m[0] not in os.environ['SKIP'].split()]
bad=[m[0] for m in M7 if open(m[1]).read().count(m[2])!=1]
if bad: print('not applicable',bad)
if 'CHECK' in os.environ: sys.exit()
SNAP=S+'/snap10'
shutil.rmtree(SNAP,ignore_errors=True)
for x in ('src','ucode','tb'): shutil.copytree(x,SNAP+'/'+x)
def run(m):
    n,f,a,b=m; d=f'{S}/mut10/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(SNAP+'/'+x,d+'/'+x)
    os.environ['CASES']=os.path.abspath('../../i486_reference/tb/privilege')
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    sh=lambda c,t=600: subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    if f in(U,P,E):
        r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode: return n,'ASSEMBLER '+r.stderr.strip().split('\n')[-1][:100]
    if sh('OBJCACHE=ccache verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" -y src --Mdir work/core --top-module tb_core src/k6_pkg.sv tb/tb_core.sv tb/core.cpp > work/b.log 2>&1').returncode: return n,'BUILD'
    res='MISSED'
    for name,c in (('pins','tb/test_pins.py work/core/Vtb_core'),):
        try: r=sh('python3 '+c,500)
        except subprocess.TimeoutExpired: res='found: %s timeout'%name; break
        if r.returncode:
            o=[l for l in r.stdout.split('\n') if l]; res='found: %s: %s'%(name,(o[0] if o else r.stderr[-100:])[:110]); break
    if res!='MISSED': shutil.rmtree(d,ignore_errors=True)
    return n,res
with ThreadPoolExecutor(int(os.environ.get('W','4'))) as ex:
    from concurrent.futures import as_completed
    for r in as_completed([ex.submit(run,m) for m in M7]): print(*r.result(),flush=True)
print('END')
