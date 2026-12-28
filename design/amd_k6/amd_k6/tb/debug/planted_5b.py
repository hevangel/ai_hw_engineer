# Planted faults of step 5b. Usage: see README.md in this folder
import sys,os,shutil,subprocess,re
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
U='ucode/k6.py'; Q='src/k6_useq.sv'; Y='src/k6_sys.sv'; H='src/k6_sched.sv'; L='src/k6_lsu.sv'; M='src/k6_mem.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'
P='ucode/protected.py'
M7=[
('unchanged',C,'module k6_core','module k6_core'),
('emc',C,"u_quad.emc    <= 1'b1;",""),
('second',C,"u_quad.second <= '0;",""),
('ipc',C,"u_quad.ipc    <= exc_pc;",""),
('hs_kind',L,"code ? F_SEG : F_STK","F_SEG"),
('hs_code',L,"code ? F_SEG : F_STK","F_STK"),
('tss_kind',L,"TSS:      check.kind = F_TSS;",""),
('tab_kind',L,"TS, 4'd9: check.kind = F_TAB;",""),
('clear_conf',Y,"&& acc[i][4:2] != 3'b111",""),
('clear_dpl',Y,"acc[i][6:5] < wdata[1:0]","acc[i][6:5] <= wdata[1:0]"),
('clear_v',Y,"d[i].v <= 1'b0;",""),
('down',L,"s.down ? a > s.limit","s.down ? a >= s.limit"),
('down_top',L,"s.big ? 33'h0_ffff_ffff : 33'h0_0000_ffff","1'b1 ? 33'h0_ffff_ffff : 33'h0_0000_ffff"),
('p_unv_zf',P,"    r.wrflg(T10, P)\n    r.wrip(T7, 4)  ","    r.wrip(T7, 4)  "),
('p_unv_ip',P,"    r.wrip(T7, 4)                                                   # the decoders are at",""+"    #"),
('p_iscode',P,'zero(T11, 8, "gp_sel")                                      # T5','zero(T11, 0x18, "gp_sel")                                      # T5'),
('p_exec_only',P,'equal(T13, const(8), "gp_sel") ','equal(T13, const(9), "gp_sel") '),
('p_data_conf',P,'equal(T13, const(12), "data_present")','equal(T13, const(99), "data_present")'),
('p_data_rpl',P,'    r.and_(T13, T8, const(3), 4)\n    below(T12, T13, "gp_sel")\n    r.label("data_present")','    r.label("data_present")'),
('p_data_sys',P,'    zero(T11, 0x10, "gp_sel")\n    r.and_(T13, T11, const(10), 4)','    r.and_(T13, T11, const(10), 4)'),
('p_ss_type',P,'    r.and_(T12, T11, const(0x1A), 4)\n    other(T12, const(0x12), "gp_sel")   ','    r.and_(T12, T11, const(0x12), 4)\n    other(T12, const(0x12), "gp_sel")   '),
('p_ss_rpl',P,'    r.and_(T12, T8, const(3), 4)\n    other(T12, T13, "gp_sel")\n',''),
('p_ts',P,'r.or_(T15, T15, T12, 4)\n    r.jmp("stack_check")','r.jmp("stack_check")'),
('p_ss_np',P,'zero(T11, -128, "ss_sel")','zero(T11, -128, "np_sel")'),
('p_target_rpl',P,'    r.and_(T12, T8, const(3), 4)\n    below(T13, T12, "gp_sel")\n    r.jmp("target_present")','    r.jmp("target_present")'),
('p_tss_sel',P,'    r.rdsr(T15, TSS)\n    r.and_(T15, T15, const(-4), 4)\n',''),
('p_tss8',P,'r.ld(T12, TSS, T5, 8, sz=4)','r.ld(T12, TSS, T5, 8, sz=2)'),
('p_top16',P,'    r.sub(T4, T4, const(1), 4)\n    r.zext(T4, T4, 1)\n    r.add(T4, T4, const(1), 4)\n','    r.zext(T4, T4, 1)\n'),
('p_new_esp',P,'    r.mov(T5, SP, 4)\n    r.mov(T5, T4, 2)','    r.mov(T5, T4, 4)\n    r.zext(T5, T5, 1)'),
('p_iopl',P,'r.movcc(ZERO, T5, T0, T5, 4)\n    r.or_(T15, T15, T5, 4)\n    r.and_(T5, T14','r.or_(T15, T15, T5, 4)\n    r.and_(T5, T14'),
('p_image_if',P,'r.movcc(CARRY, T15, T15, T0, 4)',''),
('p_enter_rpl',P,'    r.or_(T6, T6, T13, 4)\n    r.wrsr(CS, T6)','    r.wrsr(CS, T6)'),
('p_ss_wrip',P,'        if n == SS:\n            r.wrip(T7, 4) ','        if 0:\n            r.wrip(T7, 4) '),
('p_lxs',P,'load(n, lambda: r.mov(RG, T3))','load(n)'),
('p_gate_rpl',P,'        below(T12, T5, "gp_sel")\n        r.and_(T5, T11, const(0x17), 4)','        r.and_(T5, T11, const(0x17), 4)'),
('p_gate_np',P,'        r.label(kind + "_gate")\n        zero(T11, -128, "np_sel")\n','        r.label(kind + "_gate")\n'),
('p_jmpgate_rpl',P,'    r.and_(T8, T8, const(-4), 4)                                    # the RPL in a gate does not count\n',''),
('p_callout',P,'    below(T13, T12, "gp_sel")                                       # never to an outer level\n',''),
('p_call_conf',P,'nonzero(T11, 4, "call_gate_same")',''),
('p_params',P,'r.and_(T14, T10, const(31), 4)','r.and_(T14, T10, const(15), 4)'),
('p_same_ip',P,'    r.label("call_gate_same")\n    check_ip()','    r.label("call_gate_same")\n    segment(HS, T1, T2)'),
('p_inner_acc',P,'r.call("stack_ts")\n        accessed()','r.call("stack_ts")'),
('p_ret_conf',P,'        below(T13, T12, "gp_sel")\n        zero(T11, -128, "np_sel")\n        accessed()\n        keep_code()\n        r.rdsr(T5','        zero(T11, -128, "np_sel")\n        accessed()\n        keep_code()\n        r.rdsr(T5'),
('p_ret_ip',P,'        other(T5, T13, name + "_outer")\n        check_ip()','        other(T5, T13, name + "_outer")\n        segment(HS, T1, T2)'),
('p_ret_drop2',P,'            r.add(T4, T4, T14, 4)\n        new_stack()','            pass\n        new_stack()'),
('p_iret_flags',P,'r.li(T5, 0x254500)','r.li(T5, 0x244500)'),
('p_iret16',P,'            if iret == 1:\n                r.zext(T5, T5, 1)\n',''),
('p_outer_clear',P,'r.jmp("enter_outer")\n\n    for op','r.jmp("enter")\n\n    for op'),
('p_contrib',P,'r.li(T4, 0x3C01)','r.li(T4, 0x3801)'),
('p_contrib2',P,'r.li(T4, 0x3C01)','r.li(T4, 0x3C41)'),
('p_rf',P,'r.xor(T8, T8, const(0x20), 4)',''),
('p_pages2',P,'1 << 5 | 1 << 6 | 1 << 10','1 << 5 | 1 << 6'),
('p_pagec',P,'1 << 5 | 1 << 6 | 1 << 10','1 << 5 | 1 << 10'),
('p_page1',P,'1 << 5 | 1 << 6 | 1 << 10','1 << 5 | 1 << 6 | 1 << 9 | 1 << 10'),
('p_ext_pf',P,'nonzero(T8, 8, "interrupt_pm")  ','zero(T0, 0, "interrupt_pm") if 0 else None  '),
('p_ext',P,'    r.or_(T14, T14, const(1), 4)\n    r.jmp("interrupt_pm")','    r.jmp("interrupt_pm")'),
('p_down',P,'    r.handler("shutdown", alternate=True)\n    r.k(T14, 0)','    r.k(T14, 0)'),
('p_idt_lim',P,'r.add(T8, T5, const(7), 4)','r.add(T8, T5, const(6), 4)'),
('p_int_dpl',P,'bit(T14, 31, "event_gate", on=False)','r.jmp("event_gate")'),
('p_int_dpl2',P,'bit(T14, 31, "event_gate", on=False)',''),
('p_idt_np',P,'    r.label("event_gate_ok")\n    zero(T11, -128, "np_sel")','    r.label("event_gate_ok")'),
('p_ev_ip',P,'    r.label("event_same")\n    check_ip()','    r.label("event_same")\n    segment(HS, T1, T2)'),
('p_trap',P,'r.and_(T5, T5, T12, 4)                                      # IF','r.or_(T5, T5, T12, 4)                                      # IF'),
('p_nt',P,'~0x34100','~0x30100'),
('p_tf',P,'~0x34100','~0x34000'),
('p_rf_img',P,'r.xor(T5, T5, const(1), 4)\n','pass\n'),
('p_map386',P,'other(T9, const(9), "gp")','other(T9, const(9), "gp") if 0 else None'),
('p_map66',P,'r.k(T9, 0x67)','r.k(T9, 0x60)'),
('p_map2',P,'r.add(T9, T5, const(1), 4)','r.add(T9, T5, const(0), 4)'),
('p_mapw',P,'r.sub(T12, T12, const(1), 4)','r.and_(T12, T12, T12, 4)'),
('p_lldt_type',P,'other(T11, const(2), "gp_sel")',''),
('p_lldt_ti',P,'    nonzero(T8, 4, "gp_sel")\n    read_descriptor()\n    r.and_(T11, T11, const(0x1F), 4)','    read_descriptor()\n    r.and_(T11, T11, const(0x1F), 4)'),
('p_ltr_busy',P,'other(T12, const(1), "gp_sel")  ','other(T12, const(1), "gp_sel") if 0 else None  '),
('p_ltr_mark',P,'r.or_(T11, T11, const(2), 1)\n','r.or_(T11, T11, const(0), 1)\n'),
('p_lar',P,'("lar", 0x1A3E)','("lar", 0x1A3F)'),
('p_lsl',P,'("lsl", 0x0A0E)','("lsl", 0x0A1E)'),
('p_probe_conf',P,'equal(T13, const(0x1C), "visible")',''),
('p_verr',P,'equal(T12, const(8), "invisible")',''),
('p_verw',P,'r.and_(T12, T11, const(0x1A), 4)\n    other(T12, const(0x12), "invisible")','r.and_(T12, T11, const(0x12), 4)\n    other(T12, const(0x12), "invisible")'),
('p_arpl',P,'r.or_(T11, T11, T10, 4)\n        r.movcc','r.movcc'),
]
names=sys.argv[1:]
if names: M7=[m for m in M7 if m[0] in names]
if os.environ.get('SKIP'): M7=[m for m in M7 if m[0] not in os.environ['SKIP'].split()]
def run(m):
    n,f,a,b=m; d=f'{S}/mut8/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(x,d+'/'+x)
    os.environ['CASES']=os.path.abspath('../../i486_reference/tb/privilege')
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    sh=lambda c,t=600: subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    if f in(U,P):
        r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode: return n,'ASSEMBLER '+r.stderr.strip().split('\n')[-1][:100]
    if sh('verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 -y src --Mdir work/core --top-module tb_core src/k6_pkg.sv tb/tb_core.sv tb/core.cpp > work/b.log 2>&1').returncode: return n,'BUILD'
    res='MISSED'
    for name,c in (('segments','tb/test_segments.py work/core/Vtb_core'),('levels','tb/test_levels.py work/core/Vtb_core 1 250'),('protect','tb/test_protect.py work/core/Vtb_core'),('sys','tb/test_sys.py work/core/Vtb_core'),('levels2','tb/test_levels.py work/core/Vtb_core 2 900')):
        try: r=sh('python3 '+c,150)
        except subprocess.TimeoutExpired: res='found: %s timeout'%name; break
        if r.returncode:
            o=[l for l in r.stdout.split('\n') if l]; res='found: %s: %s'%(name,(o[0] if o else r.stderr[-100:])[:110]); break
    shutil.rmtree(d,ignore_errors=True)
    return n,res
with ThreadPoolExecutor(4) as ex:
    for r in ex.map(run,M7): print(*r,flush=True)
print('END')
