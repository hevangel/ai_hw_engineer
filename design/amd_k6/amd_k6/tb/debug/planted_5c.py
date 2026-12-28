# Planted faults of step 5c. Usage: see README.md in this folder
import sys,os,shutil,subprocess,re
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
U='ucode/k6.py'; Q='src/k6_useq.sv'; Y='src/k6_sys.sv'; H='src/k6_sched.sv'; L='src/k6_lsu.sv'; M='src/k6_mem.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'
P='ucode/protected.py'
M7=[
('unchanged',C,'module k6_core','module k6_core'),
('rf_always',Y,"if (!rf_new) efl[16] <= 1'b0;",""),
('rf_early',Y,"if (!rf_new) efl[16] <= 1'b0;","efl[16] <= 1'b0;"),
('rf_new',Y,"rf_new <= wdata[16];",""),
('rf_retired',C,"commit && commit_n != 2'd0","commit"),
('gate_ti',P,'        nonzero(T8, 4, "gp_sel")\n        r.call("desc")\n        r.and_(T12, T11, const(0x17), 4)','        r.call("desc")\n        r.and_(T12, T11, const(0x17), 4)'),
('gate_type',P,'other(T12, const(1), "gp_sel")                              # 1 or 9','equal(T12, const(3), "gp_sel")                              # 1 or 9'),
('direct_ti',P,'        nonzero(T8, 4, "gp_sel")\n        r.reg(CHKS, T5, T0, T8, 4)\n','        r.reg(CHKS, T5, T0, T8, 4)\n'),
('back_ts',P,'        level_code()\n        nonzero(T8, 4, "gp_sel")\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "gp_sel")\n        read_descriptor()\n        r.and_(T12, T11, const(0x17), 4)','        r.and_(T15, T8, const(-4), 4)\n        nonzero(T8, 4, "gp_sel")\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "gp_sel")\n        read_descriptor()\n        r.and_(T12, T11, const(0x17), 4)'),
('back_null',P,'        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "gp_sel")\n        read_descriptor()\n        r.and_(T12, T11, const(0x17), 4)','        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        read_descriptor()\n        r.and_(T12, T11, const(0x17), 4)'),
('back_busy',P,'other(T12, const(3), "gp_sel")                              # busy','other(T12, const(1), "gp_sel")                              # busy'),
('new_np',P,'        r.label("task_present")\n        zero(T11, -128, "np_sel")','        r.label("task_present")'),
('new_lim',P,'r.k(T3, 0x67)','r.k(T3, 0x66)'),
('new_lim16',P,'r.k(T4, 0x2B)','r.k(T4, 0x2A)'),
('new_lim_ts',P,'        r.mov(T9, T5, 4)                                            # where its descriptor is\n        level_code()','        r.mov(T9, T5, 4)                                            # where its descriptor is\n        r.and_(T15, T8, const(-4), 4)'),
('new_page1',P,'        r.ld(T8, HS, T0, 0, sz=1)\n',''),
('new_page2',P,'        r.ld(T8, HS, T3, 0, sz=1)\n',''),
('old_code',P,'level_code()                                                # ASSUMPTION A57','pass                                                # ASSUMPTION A57'),
('old_lim',P,'r.cda(TSS, T0, 0x5C, sz=2)','r.cda(TSS, T0, 0x5A, sz=2)'),
('old_lim16',P,'r.cda(TSS, T0, 0x28, sz=2)','r.cda(TSS, T0, 0x26, sz=2)'),
('old_wide',P,'nonzero(T13, 8, "task_check4")','zero(T13, 8, "task_check4")'),
('back_nt',P,'bit(T14, BACK, "task_flags", on=False)','r.jmp("task_flags")'),
('save_wide',P,'nonzero(T13, 8, "task_save4")','zero(T13, 8, "task_save4")'),
('save_ip',P,'r.st(T7, TSS, T0, at, sz=d, risk=True)','r.st(T7, TSS, T0, at, sz=2, risk=True)'),
('save_ds',P,'r.rdsr(T12, i)\n                r.st(T12, TSS','r.rdsr(T12, i ^ 1)\n                r.st(T12, TSS'),
('busy_clear',P,'r.and_(T8, T8, const(-3), 1)','r.and_(T8, T8, const(-1), 1)'),
('busy_nest',P,'bit(T14, NEST, "task_link")\n','bit(T14, SOFT and 31, "task_link")\n'),
('link',P,'r.st(T8, HS, T0, 0, sz=2)','r.and_(T8, T8, const(-1), 4)'),
('busy_back',P,'r.or_(T8, T8, const(2), 1)','r.or_(T8, T8, const(0), 1)'),
('new_acc',P,'        r.k(T5, 0x200)\n        r.or_(T2, T2, T5, 4)','        r.k(T5, 0)\n        r.or_(T2, T2, T5, 4)'),
('wide_load',P,'bit(T14, WIDE, "task_load4")','bit(T14, WIDE, "task_load4", on=False)'),
('tbit',P,'bit(T14, TBIT, "task_debug")',''),
('upper16',P,'r.k(i, -65536)','r.k(i, 0)'),
('fsgs16',P,'                r.k(T8, 0)\n                if i < count:','                if i < count:'),
('unvalid',P,'r.reg(WRDH, T0, T0, T0, 4, ext=i)                   # not','pass                   # not'),
('unvalid_ldt',P,'        r.wrsr(TS, T13)\n        r.reg(WRDH, T0, T0, T0, 4, ext=TS)','        r.wrsr(TS, T13)'),
('ts',P,'r.or_(T8, T8, const(8), 4)\n        r.wrsr(CR0','r.or_(T8, T8, const(0), 4)\n        r.wrsr(CR0'),
('cr3_wide',P,'r.reg(SRL, T9, T14, const(WIDE), 4)','r.k(T9, 1)'),
('cr3_pg',P,'r.reg(SRL, T5, T8, const(31), 4)\n        r.reg(SRL, T9','r.k(T5, 1)\n        r.reg(SRL, T9'),
('fault_new',P,'r.handler("task_fault", alternate=True)',''),
('nt_link',P,'bit(T14, NEST, "task_nt")','r.jmp("task_nt")'),
('nt_jmp',P,'        r.k(T5, ~0x4000)\n        r.and_(T12, T12, T5, 4)\n        r.label("task_nt")','        r.label("task_nt")'),
('nt_back',P,'bit(T14, BACK, "task_nt") ','pass '),
('v86_task',P,'bit(T12, 17, "task_v86")',''),
('v86_cpl',P,'        r.k(T8, 3)\n        r.wrsr(CPL, T8)\n        for i in range(6)','        r.k(T8, 0)\n        r.wrsr(CPL, T8)\n        for i in range(6)'),
('ldt_ti',P,'        level_code()\n        nonzero(T8, 4, "gp_sel")\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "task_ldt_done")','        level_code()\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "task_ldt_done")'),
('ldt_np',P,'zero(T11, -128, "gp_sel")   ','zero(T11, -128, "np_sel")   '),
('ldt_type',P,'        r.and_(T11, T11, const(0x1F), 4)\n        other(T11, const(2), "gp_sel")\n        segment(TS)','        segment(TS)'),
('cs_null',P,'        level_code()\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        r.br(ZERO, "gp_sel")\n        read_descriptor()\n        is_code()','        level_code()\n        r.reg(CHKS, T5, T0, T8, 4, st=E)\n        read_descriptor()\n        is_code()'),
('cs_conf',P,'nonzero(T11, 4, "task_conforming")',''),
('cs_dpl',P,'other(T12, T13, "gp_sel")\n        r.label("task_conforming")','r.label("task_conforming")'),
('cs_conf_dpl',P,'below(T13, T12, "gp_sel")\n        zero(T11, -128, "np_sel")\n        accessed()\n        segment(CS)\n        r.rdsr','zero(T11, -128, "np_sel")\n        accessed()\n        segment(CS)\n        r.rdsr'),
('cs_np',P,'zero(T11, -128, "np_sel")\n        accessed()\n        segment(CS)\n        r.rdsr','accessed()\n        segment(CS)\n        r.rdsr'),
('cs_acc',P,'zero(T11, -128, "np_sel")\n        accessed()\n        segment(CS)\n        r.rdsr','zero(T11, -128, "np_sel")\n        segment(CS)\n        r.rdsr'),
('order',P,'for n in (ES, DS, FS, GS):\n            r.rdsr(T8, n)','for n in (DS, ES, FS, GS):\n            r.rdsr(T8, n)'),
('data_ts',P,'r.call("data_ts")','r.call("data_desc")'),
('new_ip',P,'        r.label("task_ip")\n        r.cia(T7, 4)','        r.label("task_ip")'),
('code16',P,'bit(T14, WIDE, "task_code4")','bit(T14, WIDE, "task_code4", on=False)'),
('code_none',P,'bit(T14, 16, "task_trap")',''),
('abort',P,'bit(T14, ABORT, "shutdown")',''),
('soft_double',P,'bit(T14, 31, "double_pm", on=False)\n        r.jmp("fault_pm")','r.jmp("double_pm")'),
('hard_single',P,'bit(T14, 31, "double_pm", on=False)\n        r.jmp("fault_pm")','r.jmp("fault_pm")'),
('double2',P,'        r.label("task_double")\n        r.handler("task_double", alternate=True)\n        r.rdsr(T3, FID)\n        r.jmp("double_pm")','        r.label("task_double")\n        r.rdsr(T3, FID)\n        r.jmp("fault_pm")'),
('gate_nest',P,'    r.li(T5, 1 << NEST)\n    r.or_(T14, T14, T5, 4)\n    r.jmp("task_gate")','    r.jmp("task_gate")'),
('v_ip',P,'    r.reg(SRL, T5, T3, const(16), 4)\n    nonzero(T5, -1, "gp")',''),
('v_conf',P,'    nonzero(T11, 4, "gp_sel")\n    nonzero(T12, 3, "gp_sel")','    nonzero(T12, 3, "gp_sel")'),
('v_dpl',P,'    nonzero(T11, 4, "gp_sel")\n    nonzero(T12, 3, "gp_sel")','    nonzero(T11, 4, "gp_sel")'),
('v_null',P,'    bit(T15, 17, "enter", on=False)','    r.jmp("enter")'),
('v_order',P,'enumerate((GS, FS, DS, ES))','enumerate((FS, GS, DS, ES))'),
('m_iopl',P,'equal(T9, const(3), allowed)','equal(T9, const(2), allowed)'),
('m_wide',P,'other(T9, const(3), "gp")\n            r.jmp(allowed)','r.jmp(allowed)'),
('m_vme',P,'            r.rdsr(T9, CR4)\n            zero(T9, 1, "gp")',''),
('m_tf',P,'        bit(new, 8, "gp")\n',''),
('m_vip',P,'        nonzero(T5, 1, "gp")\n        r.li(T5, ~(VIF | 0x4500))','        r.li(T5, ~(VIF | 0x4500))'),
('m_vif',P,'~(VIF | 0x4500)','~0x4500'),
('m_nt',P,'~(VIF | 0x4500)','~(VIF | 0x500)'),
('m_nt2',P,'        r.k(T5, 0x4400)\n        r.and_(T5, T5, new, 4)','        r.k(T5, 0x400)\n        r.and_(T5, T5, new, 4)'),
('m_sti',P,'            bit(T8, 20, "gp")\n',''),
('m_pushif',P,'    r.k(T5, ~0x200)\n    r.and_(T9, T9, T5, 4)\n    r.reg(SRL, T8, T8, const(10), 4)','    r.reg(SRL, T8, T8, const(10), 4)'),
('m_pushiopl',P,'    r.k(T5, 0x3000)\n    r.or_(T9, T9, T5, 4)\n    r.k(T5, -2, 4)','    r.k(T5, -2, 4)'),
('m_popw',P,'0x244700 if wide else 0x4700)\n        r.end()\n    for','0x4700)\n        r.end()\n    for'),
('m_iretw',P,'0x254700 if wide else 0x4700','0x244700 if wide else 0x4700'),
('m_iretcia',P,'            if wide:\n                r.cia(T3, 4)\n',''),
('pvi_level',P,'    other(T9, const(3), "gp")\n    r.rdsr(T8, CR4)','    r.rdsr(T8, CR4)'),
('pvi_bit',P,'zero(T8, 2, "gp")','zero(T8, 1, "gp")'),
('port_all',P,'def allowed(imm, sz, check="port_map"):','def allowed(imm, sz, check="port_map"):\n        check = "port_map"'),
('i_386',P,'    r.and_(T9, T9, const(13), 4)\n    other(T9, const(9), "gp")\n    indexed','    indexed'),
('i_66',P,'    r.k(T9, 0x67)\n    below(T10, T9, "gp")\n    r.k(T8, 0)\n    r.ld(T8, TSS, T0, 0x66, sz=2)\n    r.reg','    r.k(T8, 0)\n    r.ld(T8, TSS, T0, 0x66, sz=2)\n    r.reg'),
('i_32',P,'r.sub(T8, T8, const(32), 4)','r.sub(T8, T8, const(31), 4)'),
('i_lim',P,'    r.sub(T8, T8, const(32), 4)\n    below(T10, T8, "gp")','    r.sub(T8, T8, const(32), 4)'),
('i_bit',P,'    r.and_(T8, T3, const(7), 4)\n    r.reg(SRL, T9, T9, T8, 4)','    r.and_(T8, T3, const(3), 4)\n    r.reg(SRL, T9, T9, T8, 4)'),
('i_sense',P,'zero(T9, 1, "int_8086")','nonzero(T9, 1, "int_8086")'),
('i_mon',P,'    other(T8, const(3), "gp")\n    r.jmp("interrupt")','    r.jmp("interrupt")'),
('i_if3',P,'r.li(T4, ~0x10300)','r.li(T4, ~0x10100)'),
('i_vif',P,'r.li(T4, ~(0x10100 | VIF))','r.li(T4, ~0x10100)'),
('i_rf',P,'r.li(T4, ~(0x10100 | VIF))','r.li(T4, ~(0x100 | VIF))'),
('i_iopl',P,'    r.k(T5, 0x3000)\n    r.or_(T9, T9, T5, 4)\n    r.label("int_8086_push")','    r.label("int_8086_push")'),
('i_ls',P,'r.ld(T6, LS, T3, 0, sz=4)','r.ld(T6, DS, T3, 0, sz=4)'),
('i_sp',P,'r.add(SP, SP, const(-6), S)','r.add(SP, SP, const(-6), 4)'),
]
names=sys.argv[1:]
if names: M7=[m for m in M7 if m[0] in names]
if os.environ.get('SKIP'): M7=[m for m in M7 if m[0] not in os.environ['SKIP'].split()]
bad=[m[0] for m in M7 if open(m[1]).read().count(m[2])!=1]
if bad: print('not applicable',bad)
if 'CHECK' in os.environ: sys.exit()
SNAP=S+'/snap9'
shutil.rmtree(SNAP,ignore_errors=True)
for x in ('src','ucode','tb'): shutil.copytree(x,SNAP+'/'+x)
def run(m):
    n,f,a,b=m; d=f'{S}/mut9/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(SNAP+'/'+x,d+'/'+x)
    os.environ['CASES']=os.path.abspath('../../i486_reference/tb/privilege')
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    sh=lambda c,t=600: subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    if f in(U,P):
        r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode: return n,'ASSEMBLER '+r.stderr.strip().split('\n')[-1][:100]
    if sh('OBJCACHE=ccache verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" -y src --Mdir work/core --top-module tb_core src/k6_pkg.sv tb/tb_core.sv tb/core.cpp > work/b.log 2>&1').returncode: return n,'BUILD'
    res='MISSED'
    for name,c in (('switch','tb/test_switch.py work/core/Vtb_core'),('tasks','tb/test_tasks.py work/core/Vtb_core 1 200'),('protect','tb/test_protect.py work/core/Vtb_core'),('segments','tb/test_segments.py work/core/Vtb_core'),('tasks2','tb/test_tasks.py work/core/Vtb_core 2 700')):
        try: r=sh('python3 '+c,500)
        except subprocess.TimeoutExpired: res='found: %s timeout'%name; break
        if r.returncode:
            o=[l for l in r.stdout.split('\n') if l]; res='found: %s: %s'%(name,(o[0] if o else r.stderr[-100:])[:110]); break
    shutil.rmtree(d,ignore_errors=True)
    return n,res
with ThreadPoolExecutor(int(os.environ.get('W','4'))) as ex:
    for r in ex.map(run,M7): print(*r,flush=True)
print('END')
