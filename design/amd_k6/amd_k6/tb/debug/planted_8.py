# Planted faults of step 8. Usage: see README.md in this folder
import sys,os,shutil,subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed
S=os.environ.get('S', os.path.abspath('work/planted'))
P='src/k6_bpred.sv'; B='src/k6_btc.sv'; F='src/k6_fetch.sv'; C='src/k6_core.sv'; Q='src/k6_storeq.sv'; M='src/k6_lsu.sv'; H='src/k6_sched.sv'; D='src/k6_decode.sv'; K='ucode/k6.py'
L=[
('unchanged',P,'module k6_bpred','module k6_bpred'),
# history table and return stack
('p_cnt_dir',P,"assign actual = from.dir ^ wrong;","assign actual = from.dir;"),
('p_cnt_sat_hi',P,"(from.cnt == 2'd3 ? 2'd3 : from.cnt + 2'd1)","(from.cnt + 2'd1)"),('p_cnt_sat_lo',P,"(from.cnt == 2'd0 ? 2'd0 : from.cnt - 2'd1)","(from.cnt - 2'd1)"),
('p_no_update',P,"if (done && from.v)\n","if (1'b0)\n"),('p_index_pc',P,"info.idx = {at, ghr};","info.idx = {4'd0, ghr};"),('p_index_hist',P,"info.idx = {at, ghr};","info.idx = {at, 9'd0};"),
('p_ghr_repair',P,"if (from.v) ghr <= {from.idx[7:0], actual};",""),('p_ghr_shift',P,"if (cond) ghr <= {ghr[7:0], dir};",""),
('p_sp_repair',P,"sp <= from.sp;",""),('p_push',P,"ras[sp]   <= push_a;","ras[sp]   <= push_a + 32'd1;"),('p_pop',P,"end else if (pop) sp <= sp - 4'd1;","end"),
('p_top_v',P,"assign top_v = ras_v[sp - 4'd1];","assign top_v = 1'b0;"),
# target cache
('b_hit_target',B,"tgt[at] == target_a && ",""),('b_hit_tag',B,"tag[at] == br_a && ",""),
('b_hit_st',B,"!(st_v && s[at] == st_addr) && ",""),('b_hit_drop',B,"!(drop_v && s[at] == drop_sa) && ",""),
('b_fill_st',B,"v[to]   <= !(st_v && fill_sa == st_addr) && !(drop_v && fill_sa == drop_sa);","v[to]   <= 1'b1;"),
('b_drop_all',B,"if ((st_v && s[i] == st_addr) || (drop_v && s[i] == drop_sa)) v[i] <= 1'b0;",""),
('b_clear',B,"if (clear || !rst_n) v <= '0;","if (!rst_n) v <= '0;"),
# fetch
('f_next',F,"base + jump_pc + (take ? 32'(b_len) : 32'd0)","base + jump_pc"),('f_tag',F,"for (int i = 0; i < 8; i++) tag[i] <= b_sa;",""),
('f_mode',F,"clear(btc_clear || mode != was)","clear(btc_clear)"),('f_mode_a20',F,"mode = {a20m, user}","mode = {1'b0, user}"),
('f_mode_user',F,"mode = {a20m, user}","mode = {a20m, 1'b0}"),('f_arm_restart',F,"if (restart || btc_clear || !rst_n) armed <= 1'b0;","if (!rst_n) armed <= 1'b0;"),
('f_arm_load',F,"else if (jump || load != 5'd0) armed <= 1'b0;",""),
('f_off',F,"assign take = jump && cached && hit && !restart;","assign take = 1'b0;"),
# core
('c_clr_iclear',C,"btc_clear = i_clear ||","btc_clear ="),('c_clr_inv',C,"(i_inv && i_mhit) ||",""),('c_clr_put',C,"|| i_put ||","||"),
('c_clr_walk',C,"|| w_req[1] ||","||"),('c_clr_flush',C,"|| tlb_flush ||","||"),('c_clr_invpg',C,"|| tlb_inv;",";"),
('c_call_ind',C,"v_modrm[5:3] == 3'd2 :","1'b0 :"),('c_call_dir',C,": is_call && branch;",": 1'b0;"),
('c_sp_group',C,"bp_new.sp  = bp_now.sp + 4'(go && call) - 4'(ret_go);","bp_new.sp  = bp_now.sp;"),
('c_cached_ret',C,".cached(!ret_go),",".cached(1'b1),"),('c_flip',C,"predicted = bp_now.cnt[1] ^ taken;","predicted = taken;"),
# decoder, scheduler, microcode
('d_ret16',D,"assign ret_pc = env0.d32 ? ret_to : {16'd0, ret_to[15:0]};","assign ret_pc = ret_to;"),
# resolution in any row, and what a wrong branch discards
('h_late_only',H,"br_ok    = br != '0 && (cc_groups(cc) & ~ok) == 4'd0 && (br_row == 3'd4 ||","br_ok    = br != '0 && (cc_groups(cc) & ~ok) == 4'd0 && br_row == 3'd4 && (br_row == 3'd4 ||"),
('h_no_fwd_x',H,"ok[g] = e[i].state == S_DONE || x1[i] || y1[i];","ok[g] = e[i].state == S_DONE || y1[i];"),
('h_fwd_val',H,"((x1[i] ? x_st : y1[i] ? y_st : e[i].sval)","(e[i].sval"),
('h_x_nostat',H,"if (older[i] && !(x1[i] && x_no_stat))","if (older[i])"),
('h_x87_early',H,"early_ok = !br_lim && (ky & x87) == '0;","early_ok = !br_lim;"),
('h_ky_row',H,"ky = br == '0 ? '0 : br - 24'd1;","ky = br == '0 ? '0 : (vec_t'(1) << {br_row, 2'b00}) - 24'd1;"),
('h_u_from',H,"u_from     = kill && exc ? q[5] : q[br_row];","u_from     = kill && exc ? q[5] : q[4];"),
('h_bp_from',H,"br_from    = q[br_row].bp;","br_from    = q[4].bp;"),
('h_kl2',H,"kl2     = cut && (l2 & ky) != '0;","kl2     = 1'b0;"),('h_klm',H,"klm     = cut && (pk & ky) != '0;","klm     = 1'b0;"),('h_ks2',H,"ks2     = cut && (s2 & ky) != '0;","ks2     = 1'b0;"),
('h_sq_open',H,"sq_open = (s2 & ~ky) == '0;","sq_open = 1'b1;"),('h_sq_open0',H,"sq_open = (s2 & ~ky) == '0;","sq_open = 1'b0;"),
('h_sq_fault',H,"e[i].state == S_DONE && !e[i].fault && e[i].unc) sq_n++;","e[i].state == S_DONE && e[i].unc) sq_n++;"),
('h_sq_drop',H,"sq_drop = cut;","sq_drop = 1'b0;"),
('h_cc_held',H,"(leave & ~(cut ? ky : '0)) != '0","leave != '0"),
('h_x1',H,"x1_v  <= xgo && (x0 & k) == '0;","x1_v  <= xgo;"),('h_y1',H,"y1_v  <= ygo && (y0 & k) == '0;","y1_v  <= ygo;"),
('h_lu1',H,"(lgo0 && (l0 & k) == '0)","lgo0"),('h_su1',H,"(sgo0 && (s0 & k) == '0)","sgo0"),('h_lu2',H,"(lgo1 && (l1 & k) == '0)","lgo1"),('h_su2',H,"(sgo1 && (s1 & k) == '0)","sgo1"),
('m_mv_kl2',M,"((lmiss && !kl2) ||","(lmiss ||"),('m_put',M,".put(sput && !ks2),",".put(sput),"),('q_gone',Q,"if (young && drop) gone++;","if (young && drop && q[i].last) gone++;"),
('k_ret_check',K,'r.br(ZERO ^ 1, "ret_wrong%02x" % op)\n','pass\n'),
]
names=sys.argv[1:]
bad=[m[0] for m in L if open(m[1]).read().count(m[2])!=1]
if bad: print('not applicable',bad)
if 'CHECK' in os.environ: sys.exit()
if names: L=[m for m in L if m[0] in names]
SNAP=S+'/snap8'
shutil.rmtree(SNAP,ignore_errors=True)
for x in ('src','ucode','tb'): shutil.copytree(x,SNAP+'/'+x)
W=int(os.environ.get('W','4'))
def run(m):
    n,f,a,b=m; d=f'{S}/mut8/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(SNAP+'/'+x,d+'/'+x)
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    def sh(c,t=600): return subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    V='OBJCACHE=ccache verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" -y src --Mdir work/%s --top-module tb_%s src/k6_pkg.sv tb/tb_%s.sv tb/%s.cpp > work/b.log 2>&1'
    if f==K:
        r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode: return n,'ASSEMBLER '+r.stderr[-100:]
    if sh(V%(('core',)*4)).returncode: return n,'BUILD'
    res=''
    if f in (H,Q,M) or n=='unchanged':
        if sh(V%(('exec',)*4)).returncode: return n,'BUILD'
        try: r=sh('python3 tb/test_exec.py work/exec/Vtb_exec 1 1000',900)
        except subprocess.TimeoutExpired: r=None; res='exec timeout'
        if r and r.returncode: res='exec: '+([l for l in r.stdout.split('\n') if ' wrong' in l and ' 0 wrong' not in l] or [r.stderr[-100:]])[0][:120]
        if res and n!='unchanged':
            shutil.rmtree(d,ignore_errors=True); return n,res
    for name,c in () if res else (('branch','test_branch.py work/core/Vtb_core 1 100'),('core','test_core.py work/core/Vtb_core 1 300 rules smc'),
                   ('pins','test_pins.py work/core/Vtb_core "smc.*" "db.*" "intr*" "init*" "smm*" "ferr*" "debug.*" "mmx.wrong*" "mmx.kill*" "branch.*"'),('branch2','test_branch.py work/core/Vtb_core 2 400 random')):
        try: r=sh('python3 tb/'+c,900)
        except subprocess.TimeoutExpired: res=name+' timeout'; break
        if r.returncode:
            o=[l for l in r.stdout.split('\n') if 'expected' in l or l.startswith(('branch ','rule ','forget','smc '))] or [l for l in r.stdout.split('\n') if l]
            res='%s: %s'%(name,(o[0] if o else r.stderr[-100:])[:120]); break
    # what simulation does not see in the scheduler may break its proof
    if not res and f in (B,Q):
        y=os.environ.get('YOSYS','yosys'); top='k6_btc -G E=4' if f==B else 'k6_storeq'
        sh(f'{y} -Q -p "read_slang --threads 1 -D FORMAL --top {top} src/k6_pkg.sv {f}; hierarchy -check -auto-top; proc; flatten; opt_expr; delete -output w:cov %n; opt_clean -purge; memory_collect; async2sync; chformal -lower; memory_map; opt -full; opt_clean; sat -set-assumes -tempinduct -prove-asserts -seq 1 -maxsteps 1" > work/proof.log 2>&1',1500)
        if 'proven: SUCCESS' not in open(d+'/work/proof.log').read(): res='proof'
    if not res and f==H:
        y=os.environ.get('YOSYS','yosys')
        sh(f'{y} -Q -p "read_slang --threads 1 -D FORMAL --top k6_sched src/k6_pkg.sv src/k6_operand.sv src/k6_sched.sv; hierarchy -check -auto-top; proc; flatten; opt_expr; delete -output w:cov %n; opt_clean -purge; memory_collect; async2sync; chformal -lower; memory_map; opt -full; opt_clean; sat -set-assumes -tempinduct -prove-asserts -seq 1 -maxsteps 1" > work/proof.log 2>&1',1500)
        if 'proven: SUCCESS' not in open(d+'/work/proof.log').read(): res='proof'
    if n!='unchanged': shutil.rmtree(d,ignore_errors=True)
    return n,res or 'MISSED'
with ThreadPoolExecutor(W) as ex:
    if not names or 'unchanged' in names: print(*run(L[0]),flush=True); L=L[1:]
    for r in as_completed([ex.submit(run,m) for m in L]): print(*r.result(),flush=True)
print('END')
