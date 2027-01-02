# Planted faults of step 3. Usage: see README.md in this folder
import sys,os,shutil,subprocess,time
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
M=[
# TLB
('tlb_flush','tlb',"if (flush || !rst_n) begin","if (!rst_n) begin"),
('tlb_inv','tlb',"if (tag[w][inv_la[S-1:0]] == inv_la[19:S]) v[w]","if (w == 0 && tag[w][inv_la[S-1:0]] == inv_la[19:S]) v[w]"),
('tlb_invbig','tlb',"if (btag[i] == inv_la[19:10]) bv[i] <= 1'b0;",";"),
('tlb_bigpfn','tlb',"ent[p].pfn[9:0] = la[p][9:0];",""),
('tlb_dup','tlb',"if (v[w][fs] && tag[w][fs] == fill_la[19:S]) fw = w != 0;",";"),
('tlb_bigdup','tlb',"if (bv[i] && btag[i] == fill_la[19:10]) fb = B'(i);",";"),
# code cache
('ic_put_other','icache',"if (m_put && !m_sect) v[w][s][!m_a[0]] <= 1'b0;",""),
('ic_inv','icache',"((m_inv && m_hit) || m_put)","(m_put)"),
('ic_clear','icache',"if (clear || !rst_n) v[w][s] <= 2'b00;","if (!rst_n) v[w][s] <= 2'b00;"),
('ic_way','icache',"if (!m_sect) mw =","if (1'b1) mw ="),
# data cache
('dc_put_other','dcache',"if (m_put && !m_sect) st[w][s][!ms_l] <= INV;",""),
('dc_tag','dcache',"m_adr   = {tag[mw][ms], ms, ml};","m_adr   = {tag[0][ms], ms, ml};"),
('dc_be','dcache',"if (s_be[i]) data[sw]","if (s_be[i] || i == 7) data[sw]"),
('dc_clear','dcache',"if (clear || !rst_n) st[w][s]","if (!rst_n) st[w][s]"),
# store queue
('sq_young','storeq',"young = l_open;","young = 1'b0;"),
('sq_skip','storeq',"if (young) skip--;",""),
('sq_order','storeq',"for (int i = 0; i < 7; i++)\n                if (older","for (int i = 6; i >= 0; i--)\n                if (older"),
('sq_c2','storeq',"l_all = (l_be & ~c2.be) == 8'd0;","l_all = 1'b1;"),
('sq_all','storeq',"l_all  = (l_be & ~q[i].be) == 8'd0;","l_all  = 1'b1;"),
('sq_kill','storeq',"n <= kill ? 3'd0 :","n <= 1'b0 ? 3'd0 :"),
# load and store unit
('ls_user','lsu',"(!user || t.u) &&",""),
('ls_wp','lsu',"(t.w || (!user && !wp))","(t.w || !user)"),
('ls_dirty','lsu',"(t.d && (t.w","((t.w"),
('ls_rmw','lsu',"lwr <= lu1_op[35:32] == M_LDST;","lwr <= 1'b0;"),
('ls_lpage','lsu',"if (l_next) l_ok <= l_ok && lla[11:3] != 9'h1ff;",""),
('ls_spage','lsu',"assign sthis  = spart && spage ? st1 : st0;","assign sthis  = st0;"),
('ls_hold2','lsu',"|| (scross && lcur[11:3] == sq1)",""),
('ls_hold','lsu',"(su2_v && su2_older && (","(1'b0 && ("),
('ls_part','lsu',"            (any && !all);","            1'b0;"),
('ls_req_safe','lsu',"(mpark ? lm_safe : lu2_safe)","1'b1"),
('ls_lock','lsu',"s_we    = !d_lock;","s_we    = 1'b1;"),
('ls_fill','lsu',"&& !(fill_v && fill_a == d_la[28:2])",""),
('ls_wb','lsu',"s_new   = s_wb ? EXC : SHR;","s_new   = EXC;"),
('ls_cr2','lsu',"if (lflt) lu2_data = {32'd0, lcur};","if (lflt) lu2_data = {32'd0, lla};"),
('ls_nwcd','lsu',"|| (s_state == SHR && cd && nw)",""),
('ls_nofill','lsu',"(nofill || s_denied)","1'b0"),
# memory control
('m_hole','mem',"(s_a[15] || s_a[14])","(s_a[15])"),
('m_alloc_pcd','mem',"alloc = !cd && !ci && !s_pcd &&","alloc = !cd && !ci &&"),
('m_dir_u','mem',"ok_u    = ent[2] && (!leaf || dir_u);","ok_u    = ent[2];"),
('m_dir_w','mem',"ok_w    = ent[1] && (!leaf || dir_w);","ok_w    = ent[1];"),
('m_a_bit','mem',"need_a  = !ent[5];","need_a  = !ent[5] && leaf;"),
('m_bad_big','mem',"bad     = !ent[0] || ((leaf || ent_big) &&","bad     = !ent[0] || ((leaf) &&"),
('m_pse','mem',"!leaf && pse && ent[7]","!leaf && ent[7]"),
('m_vic1','mem',"d_put  = !d_vic || (vl_q && !d_set);","d_put  = !d_vic || vl_q;"),
('m_vl','mem',"st   <= EVICT;\n                        vl_q <= 1'b0;","st   <= EVICT;\n                        vl_q <= 1'b1;"),
('m_pwt','mem',"d_new = pwt || !wb ? SHR : EXC;","d_new = !wb ? SHR : EXC;"),
('m_wbwt','mem',"d_new = pwt || !wb ? SHR : EXC;","d_new = pwt ? SHR : EXC;"),
('m_code_d','mem',"d_lock = 1'b1;\n                d_rd   = d_state == MOD;\n                d_set  = d_state != INV;","d_lock = 1'b1;\n                d_rd   = d_state == MOD;\n                d_set  = 1'b0;"),
('m_snoop_i','mem',"SNOOP: begin\n                i_inv = 1'b1;","SNOOP: begin\n                i_inv = job == J_LOAD;"),
('m_ken','mem',"cache && (first ? r.ken : ken) ? EVICT","cache ? EVICT"),
('m_scan','mem',"assign scan_end = !f_wb || (ix == 10'h3ff && d_state != MOD);","assign scan_end = !f_wb || ix == 10'h3ff;"),
('m_ccr','mem',"if (f_done) ccr_v <= 1'b0;",""),
('m_updbad','mem',"{2{bad ? ent : ent_new}}","{2{ent_new}}"),
('m_scan_wb','mem',"assign scan_end = !f_wb ||","assign scan_end = 1'b0 ||"),
# fetch
('f_stale','fetch',"if (restart || jump || stale) hv <= 1'b0;","if (restart || jump) hv <= 1'b0;"),
('f_stale2','fetch',"if (t_ok && !stale) most","if (t_ok) most"),
('f_smcbuf','fetch',"&& tag[w0 + 3'(i)] == st_addr) smc = 1'b1;","&& 1'b0) smc = 1'b1;"),
('f_smcpfx','fetch',"smc = pfx && pfx_tag == st_addr;","smc = 1'b0;"),
('f_smccache','fetch',"if (t_ok && ((i_hit && !stale) || hv) && pa[16:2] == st_addr) smc = 1'b1;",""),
('f_user','fetch',"(t_hit && (!user || t_look.u))","t_hit"),
('f_fault','fetch',"if (restart || jump || !rst_n) fault <= 1'b0;","if (jump || !rst_n) fault <= 1'b0;"),
('f_sa2','fetch',"assign sa2   = tag[lend[3:1]];","assign sa2   = sa1;"),
# scheduler
('s_smc_hit','sched',"if (q[r].v && (q[r].sa1 == st_addr || q[r].sa2 == st_addr)) smc_hit = 1'b1;",";"),
('s_smc_row0','sched',"for (int r = 0; r < 5; r++)\n            if (q[r].v && (q[r].sa1","for (int r = 1; r < 5; r++)\n            if (q[r].v && (q[r].sa1"),
('s_smc_ok','sched',"!wrip)) && !smc_hit;","!wrip));"),
('s_trap_st','sched',"&& safe[0][k] && !smc_trap","&& safe[0][k]"),
('s_trap_ld','sched',"if (i < 20 && smc_trap) ok = 1'b0;","if (1'b0) ok = 1'b0;"),
('s_safe_unc','sched',"e[i].wrong || e[i].unc || is_wrip(e[i])) ok","e[i].wrong || is_wrip(e[i])) ok"),
('s_smcpc','sched',"for (int r = 0; r < 5; r++) if (q[r].v) smc_pc","for (int r = 0; r < 4; r++) if (q[r].v) smc_pc"),
]
def run(m):
    name,f,a,b=m; d=f'{S}/mut4/{name}'; shutil.rmtree(d,ignore_errors=True)
    shutil.copytree('src',d+'/src'); shutil.copytree('tb',d+'/tb'); os.mkdir(d+'/work')
    p=f'{d}/src/k6_{f}.sv'; s=open(p).read(); assert s.count(a)==1,(name,s.count(a)); open(p,'w').write(s.replace(a,b))
    r=subprocess.run('verilator --cc --exe --build -j 1 -O1 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O0 -y src --Mdir work/core --top-module tb_core src/k6_pkg.sv tb/tb_core.sv tb/core.cpp',shell=True,cwd=d,capture_output=True,text=True)
    if r.returncode: return name,'BUILD '+(r.stdout+r.stderr)[-300:]
    res=[]
    for a in ('1 1 rules',):
        r=subprocess.run(f'timeout 200 python3 tb/test_core.py work/core/Vtb_core {a}',shell=True,cwd=d,capture_output=True,text=True)
        k=a.split()[2]
        if r.returncode: res.append(k+':FOUND '+' / '.join(l[:90] for l in r.stdout.splitlines() if l.startswith('rule '))[:200]); break
        res.append(k+':missed')
    shutil.rmtree(d+'/work'); return name,' '.join(res)
for n,f,a,b in M:
    c=open(f'src/k6_{f}.sv').read().count(a)
    if c!=1: print('BAD',n,c); 
if len(sys.argv)>1:
    assert subprocess.run('python3 tb/test_core.py work/core/Vtb_core 1 1 rules',shell=True).returncode==0,'baseline'
    L=[m for m in M if len(sys.argv)<3 or m[0] in sys.argv[2:]]
    with ThreadPoolExecutor(int(sys.argv[1])) as ex:
        for r in ex.map(run,L): print(*r,flush=True)
