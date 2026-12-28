# Planted faults of step 6. Usage: see README.md in this folder
import sys,os,shutil,subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed
S=os.environ.get('S', os.path.abspath('work/planted'))
F='src/k6_fpu.sv'; A='src/k6_fadd.sv'; R='src/k6_fround.sv'; P='src/k6_fspec.sv'; DV='src/k6_fdiv.sv'
H='src/k6_sched.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'; M='src/k6_mem.sv'; X='ucode/x87.py'
L=[
('unchanged',F,'module k6_fpu','module k6_fpu'),
('a_zero_rc',A,"rc == 2'd1) : swap","1'b0) : swap"),('a_lostsub',A," - 141'(lost)",""),('a_far',A,"lost = !less.z;","lost = 1'b0;"),
('r_even',R,"half && (rest || last)","half && rest"),('r_near',R,"half && (rest || last)","half"),('r_down',R,"2'd1: up = a.s && pe","2'd1: up = 1'b0"),('r_up',R,"!a.s && pe","1'b0"),
('r_carry',R,"m[68] ? e + 18'sd1 : e;","e;"),('r_tiny',R,"e2 < emin;","e < emin;"),('r_lost',R,"a.st || lost ||","a.st ||"),('r_wrapu',R,"r.e = e2 + WRAP;","r.e = e2;"),('r_wrapo',R,"r.e = e2 - WRAP;","r.e = e2;"),
('r_infrc',R,"inf = rc == 2'd0 || (rc == 2'd1 && a.s) || (rc == 2'd2 && !a.s);","inf = 1'b1;"),('r_ue',R,"ue   = low ? pe : tiny;","ue   = low ? 1'b1 : tiny;"),('r_ue2',R,"ue   = low ? pe : tiny;","ue   = low ? pe : 1'b0;"),('r_ope',R,"                pe  = 1'b1;\n                inf","                inf"),
('f_cwbit',F,"st.cw[5:0]} | 16'h0040","st.cw[5:0]}"),('f_dfl',F,"d.o != FO_LD, ie} &","1'b1, ie} &"),('f_cmpneed',F,"if (pre && !(needs && d.o inside {FO_COM, FO_UCOM, FO_TST}))","if (pre)"),
('f_eq0',F,"(a.n.s == b.n.s || a.zero)","(a.n.s == b.n.s)"),('f_sc',F,"b.n.e < 18'sd0 ? 18'sd0","1'b0 ? 18'sd0"),
('f_premc2',F,"else if (hit) q_n.ccm = 3'b010;","else if (hit) q_n.ccm = 3'b000;"),('f_part',F,"partial = apart >= 18'sd64","partial = apart >= 18'sd63"),('f_near',F,"if (partial) near <= 1'b0;",""),('f_rup',F,"&& dq[0]));\n    assign rest","&& 1'b0));\n    assign rest"),
('f_q1',F,"dq[1] ^ (r_up && dq[0])","dq[1]"),('f_q2',F,"dq[2] ^ (r_up && dq[1:0] == 2'd3)","dq[2]"),
('f_exact',F,"pe || prg)","pe)"),('f_uelow',F,"(ue || (prg && low))","ue"),('f_restz',F,"                        if (rest == 73'd0) {q.dir, q.x} <= {1'b1, ds, 79'd0};\n",""),('f_root',DV,"r | 73'(sq && rad != '0)","r"),('f_bars',F,"(ue && !st.cw[4]));","1'b0);"),('f_bars2',F,"((oe && !st.cw[3]) ||","(1'b0 ||"),
('f_c1prem',F,"ex2 || d.o inside {FO_PREM, FO_PREM1} ? q.c1","ex2 ? q.c1"),('f_ex2',F,"ex2 || d.o inside {FO_PREM, FO_PREM1} ? q.c1","d.o inside {FO_PREM, FO_PREM1} ? q.c1"),
('f_ioverfl',F,"fl = {q.fl[6], 6'd1};","fl = fl | 7'd1;"),('f_iover16',F,"ival > 64'h7fff + 64'(fx.s)","ival > 64'h7fff"),('f_iover64',F,"ival > 64'h7fffffffffffffff + 64'(fx.s)","ival > 64'h7fffffffffffffff"),('f_bcdmax',F,"ival > 64'd999999999999999999 :","ival >= 64'd999999999999999999 :"),
('f_keep',F,"if (!d.keep) st_n.c1 = c1;","st_n.c1 = c1;"),('f_pop2',F,"if (d.pop == 2'd2) st_n.emp[st.top + 3'd1] = 1'b1;",""),('f_clex',F,"FO_CLEX:  st_n.fl = 7'd0;","FO_CLEX:  st_n.fl[5:0] = 6'd0;"),('f_initcw',F,"13'h033f","13'h003f"),
('f_swapped',F,"(b.n.e == a.n.e && b.n.m > a.n.m)","1'b0"),('f_t1s',F,"                                t[1].s <= 1'b0;\n",""),
('f_undost',F,"st  <= old.st;",""),('f_undox',F,"else if (old.we) rf[old.i] <= old.x;",""),('f_undoxch',F,"if (old.xch) {rf[old.i], rf[old.j]} <= {rf[old.j], rf[old.i]};\n                else if","if"),('f_late',F,"(!(d.late ||","(!("),('f_latexch',F,"(d.o == FO_XCH && (ra.empty || rb.empty))","1'b0"),('f_lateldcw',F,"(d.o == FO_LDCW && es))","1'b0)"),
('f_sdkill',F,"!rst_n || kill ? 3'd0 : at;","!rst_n ? 3'd0 : at;"),('f_sdroom',F,"(sd_n <= 3'd2)","(sd_n <= 3'd4)"),('f_used',F,"waits > open ? waits : open;","open;"),('f_used2',F,"waits > open ? waits : open;","waits;"),('f_laq',F,"if (!rst_n || kill) {laq_in, laq_out} <= '0;","if (!rst_n) {laq_in, laq_out} <= '0;"),
('f_bldneg0',F,"if (bin == 64'd0) {q.dir, q.x} <= {1'b1, bsgn, 79'd0};","if (bin == 64'd0) {q.dir, q.x} <= {1'b1, 80'd0};"),('f_bbadhi',F,"bbad ? 64'hffff :","1'b0 ? 64'hffff :"),
# in the core
('c_wait_eslast',C,"(es && (!none_left || (!ne && !ignne)))","(es && !ne && !ignne)"),('c_ignne',C,"(!ne && !ignne)","!ne"),('c_ne',C,"(!ne && !ignne)","!ignne"),('c_unm',C,"((unmasked || new_cw) && !settled)","(new_cw && !settled)"),('c_newcw',C,"((unmasked || new_cw) && !settled)","(unmasked && !settled)"),
('c_ferrhold',C,"es && (ferr || (fp_ins","es && ((fp_ins"),('c_ferrset',C,"es && (ferr || (fp_ins","es && (ferr || (1'b1"),('c_ferrleft',C,"fp_ins && settled && none_left &&","fp_ins && settled &&"),('c_ferrsettled',C,"fp_ins && settled && none_left &&","fp_ins && none_left &&"),('c_ferres',C,"rst_n && es && (","rst_n && ("),
('c_ferrtake',C,"!u_busy && !take && !restart","!u_busy && !restart"),('c_na',C,"fpu_na(em || ts)","fpu_na(em)"),('c_na2',C,"fpu_na(em || ts)","fpu_na(ts)"),('c_waitna',C,"wait_na(mp && ts)","wait_na(ts)"),('c_waitna2',C,"wait_na(mp && ts)","wait_na(1'b0)"),('c_err',C,"fpu_err(es && ne)","fpu_err(es)"),('c_err0',C,"fpu_err(es && ne)","fpu_err(1'b0)"),
('c_quiet',C,"ordered && fp_idle &&","ordered &&"),
('d_waitna',D,"!f0 && op0 == 8'h9b && wait_na","1'b0"),('d_insna',D,"!x_ud && !x_na && waits","!x_ud && waits"),('d_plain',D,"if (plain) ops = l_ops;",""),
('h_busy',H,"x_stat = !fp_busy;","x_stat = 1'b1;"),('h_older',H,"if (e[j].fw) x_stat = 1'b0;","if (e[j].fw) x_stat = !fp_busy;"),
('h_barrier',H,"if (is_fpstate(e[i].op) && e[i].state != S_DONE) open = 1'b0;",""),('h_none',H,"if (su2_fp && sd_none) n[i].unc = 1'b0;",""),('h_hi1',H,"n[i].hi    = lu2_data[63:32];",""),('h_hi2',H,"n[i].hi    = lm_data[63:32];",""),('h_fop',H,"q[i / 4].emc ? q[i / 4].env.fop :","1'b0 ? 11'd0 :"),
('m_ack1',M,"f_req && !acks","f_req"),('m_ack4',M,"c_req && !acks","c_req"),('m_ack5',M,"w_req != 2'b00 && !acks","w_req != 2'b00"),
('x_fstpcda',X,"    r.cda(OS, T6, 8, sz=2, asz=4)\n    r.stf(FS_LO","    r.stf(FS_LO"),('x_fbstpcda',X,"    r.cda(OS, T6, 8, sz=2, asz=4)\n    r.fp(FI_BST","    r.fp(FI_BST"),('x_envcda',X,"            r.cda(OS, T6, n * i, sz=n, asz=4)\n","            pass\n"),('x_savecda',X,"                r.fmem(12, 9, F8, OS, T3, 10 * i)\n                r.fmem(12, 9, F2, OS, T3, 10 * i + 8)\n","                pass\n"),
('x_loadcda',X,"                r.fmem(1, 10, F8, OS, T3, 10 * i)\n                r.fmem(1, 10, F2, OS, T3, 10 * i + 8)\n","                pass\n"),('x_mask',X,"r.or_(T8, T8, const(MASKS), 4)","r.mov(T8, T8, 4)"),('x_wide',X,"in (T8, T9, T10) + ((T14,)","in (T8, T9) + ((T14,)"),('x_zext',X,"                r.zext(reg, reg, 1)\n","                pass\n"),
('x_real1',X,"r.li(T3, 0xFFFFF000)","r.li(T3, 0xFFFF0000)"),('x_real2',X,"r.li(T4, 0x0FFFF000)","r.li(T4, 0x000FF000)"),('x_initsave',X,"    r.fp(FI_INIT)\n    r.end()\n    r.label(\"fregs_load\")","    r.end()\n    r.label(\"fregs_load\")"),
('x_restart1',X,'    r.label("fpu_restart")\n    r.wrip(T7, 4)','    r.label("fpu_restart")'),('x_restart2',X,"raw=True)\n    r.wrip(T7, 4)","raw=True)"),('x_xtdp',X,"r.fp(sub, ip=True)","r.fp(sub)"),('x_fldcw',X,"r.ldf(FI_LDCW, F2, OS, T6)","r.ldf(FI_LDCW, F2, OS, T6, ip=True)"),
]
names=sys.argv[1:]
bad=[m[0] for m in L if open(m[1]).read().count(m[2])!=1]
if bad: print('not applicable',bad)
if 'CHECK' in os.environ: sys.exit()
if names: L=[m for m in L if m[0] in names]
SNAP=S+'/snap12'
if not os.environ.get('KEEP'):
    shutil.rmtree(SNAP,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(x,SNAP+'/'+x)
W=int(os.environ.get('W','4'))
def run(m):
    n,f,a,b=m; d=f'{S}/mut12/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(SNAP+'/'+x,d+'/'+x)
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    env=dict(os.environ,CASES=os.path.abspath('../../i486_reference/tb/privilege'))
    def sh(c,t=600): return subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t,env=env)
    V='OBJCACHE=ccache verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" -y src --Mdir work/%s --top-module tb_%s src/k6_pkg.sv tb/tb_%s.sv tb/%s.cpp > work/b.log 2>&1'
    unit=f in (A,R,P,F,DV) and n!='f_lateldcw'; res=''
    if unit or n=='unchanged':
        if sh(V%(('fpu',)*4)).returncode: return n,'BUILD'
        for seed in (1,2):
            try: r=sh(f'work/fpu/Vtb_fpu {seed} 200000',90)
            except subprocess.TimeoutExpired: res='unit timeout'; break
            if r.returncode: res='unit: '+(r.stdout.strip().split('\n') or [''])[0][:120]; break
    if not res and (not unit or n=='unchanged'):
        if f==X:
            r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
            if r.returncode: return n,'ASSEMBLER '+r.stderr[-100:]
        if sh(V%(('core',)*4)).returncode: return n,'BUILD'
        for name,c in (('pins','test_pins.py work/core/Vtb_core "ferr*" "fpu*" "mf*" "nm.*" "esc*" "reset*" "env*" "smc*" "db.*" "intr*" "init*" "smm*"'),('x87','test_x87.py work/core/Vtb_core 1 60 --ops 80'),('protect','test_protect.py work/core/Vtb_core'),('x87b','test_x87.py work/core/Vtb_core 2 200 --ops 80')):
            try: r=sh('python3 tb/'+c,300)
            except subprocess.TimeoutExpired: res=name+' timeout'; break
            if r.returncode:
                o=[l for l in r.stdout.split('\n') if l]; res='%s: %s'%(name,(o[0] if o else r.stderr[-100:])[:120]); break
    if n!='unchanged': shutil.rmtree(d,ignore_errors=True)
    return n,res or 'MISSED'
with ThreadPoolExecutor(W) as ex:
    if not names or 'unchanged' in names: print(*run(L[0]),flush=True); L=L[1:]
    for r in as_completed([ex.submit(run,m) for m in L]): print(*r.result(),flush=True)
print('END')
