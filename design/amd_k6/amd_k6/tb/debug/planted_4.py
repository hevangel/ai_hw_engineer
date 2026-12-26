# Planted faults of step 4. Usage: see README.md in this folder
import sys,os,shutil,subprocess
from concurrent.futures import ThreadPoolExecutor
S=os.environ.get('S', os.path.abspath('work/planted'))
B=[
('na_skip',"assign na     = !na_n && !na_skip &&","assign na     = !na_n &&"),
('trans_pipe',"alone || !na_q ? DATA_NA : PIPE_A;","alone ? DATA_NA : PIPE_A;"),
('no_trans',"PIPE_D:  ns = !lastb ? PIPE_D : turn ? TRANS :","PIPE_D:  ns = !lastb ? PIPE_D :"),
('no_trans_a',"PIPE_A:  ns = !lastb ? PIPE_D : turn ? TRANS : DATA;","PIPE_A:  ns = !lastb ? PIPE_D : DATA;"),
('boff_idle',"if (!boff_n) ns = IDLE;",""),
('locked_over',"return x.mio && !x.lock;","return x.mio;"),
('io_over',"return x.mio && !x.lock;","return !x.lock;"),
('hold_inlock',"assign hlda_d = hold_q && st == IDLE && !inlock;","assign hlda_d = hold_q && st == IDLE;"),
('hold_start',"(!hold || inlock)","1'b1"),
('ahold_start',"(regular ? !ahold : pick_v","(regular ? 1'b1 : pick_v"),
('wb_early',"pick_v && !hitm_n && hitm_q)","pick_v)"),
('wb_one',"pick_v && !hitm_n && hitm_q)","pick_v && !hitm_n)"),
('wb_last',"if (hm) pick = hm_at;",""),
('two_lines',"&& !(p.wr && p.burst && wline != 2'b00)",""),
('order',"old   <= v[1:0] == 2'b00 ? at[0] : !at[0];","old   <= at[0];"),
('ordered_ew',"assign ordered = ew_ok && wsingle","assign ordered = wsingle"),
('ordered_w',"assign ordered = ew_ok && wsingle == 2'b00;","assign ordered = ew_ok;"),
('eads_two',"!a_oe && !a_oe_q && !eads_q","!a_oe && !eads_q"),
('eads_next',"!a_oe_q && !eads_q && hitm_n","!a_oe_q && hitm_n"),
('eads_hitm',"&& !eads_q && hitm_n;","&& !eads_q;"),
('mine',"|| mine != 2'b00;\n            hitm_r","|| 1'b0;\n            hitm_r"),
('mine_m',"hm     <= sr.hitm || mine != 2'b00;","hm     <= sr.hitm;"),
('qw',"c[cur].addr[1:0] ^ beat","c[cur].addr[1:0] + beat"),
('ken_first',"if (!kv && (brdy ||","if ((brdy ||"),
('ken_second',"if (st == PIPE_D && na && !nkv) {nkv","if (1'b0) {nkv"),
('ken_both',"{kv, kk, kb} <= st == PIPE_D && na && !nkv ? {1'b1, !ken_n, wbwt} : {nkv, nkk, nkb};","{kv, kk, kb} <= {nkv, nkk, nkb};"),
('write_ken',"(!write && !k)","(!k)"),
('brdyc',"(!brdy_n || !brdyc_n)","!brdy_n"),
('scyc_off',"                scyc   <= 1'b0;\n",""),
('lock_more',"c[cur].lock && !c[cur].more","c[cur].lock"),
('doe_trans',"d_oe <= c[dcur].wr && (ns inside {DATA, DATA_NA, PIPE_A, PIPE_D});","d_oe <= c[dcur].wr && (ns inside {DATA, DATA_NA, PIPE_A, PIPE_D, TRANS});"),
('dcur',"assign dcur  = lastb && (st == PIPE_A || st == PIPE_D) ? nxt : cur;","assign dcur  = cur;"),
('parity_be',"(c[cur].be[i] || !one)","1'b1"),
('parity_burst',"(c[cur].be[i] || !one)","c[cur].be[i]"),
('parity_inta',"if (!c[cur].mio && !c[cur].dc && c[cur].be[4]) par = 1'b0;",""),
('pchk_late',"pchk_n <= !par_q;","pchk_n <= !(brdy && !write && par);"),
('boff_beat',"                beat         <= 2'd0;\n            end\n            // ---- Inq","            end\n            // ---- Inq"),
('boff_kv',"                {kv, nkv}    <= 2'b00;\n                na_q",  "                na_q"),
('boff_naq',"                na_q         <= 1'b0;\n",""),
('hit_hold',"            end else if (!hm) hitm_n <= 1'b1;","            end else hitm_n <= 1'b1;"),
('hitm_stuck',"if (lastb && hm && cur == hm_at) hm <= 1'b0;","if (lastb && hm) hm <= 1'b0;"),
('ap',"ap_o     <= ^c[pick].addr[28:2];","ap_o     <= ^c[pick].addr;"),
('apchk',"if (eads) ap_bad","ap_bad"),
('breq',"breq  <= go || (v & ~on) != 3'd0;","breq  <= go;"),
('hlda_reset',"scyc, hlda, hold_q}","scyc, hold_q}"),
('inlock_reset',"            inlock <= 1'b0;\n            ew_ok  <=","            ew_ok  <="),
('cd_pcd',"burst: 1'b1, pcd: cd,","burst: 1'b1, pcd: 1'b0,"),
]
P=[
('init_nmi',"                nmi_q  <= 1'b0;                  // DS 7.4\n",""),
('init_flush',"nmi_q  <= 1'b0;                  // DS 7.4","{nmi_q, flush_q}  <= 2'b0;"),
('bf',"3'b011: ratio <= 4'd11;","3'b011: ratio <= 4'd12;"),
('level',"s2[3:0] & ~s3[3:0]","s2[3:0]"),
('float',"float_all <= 1'b0;",""),
('drive',"drive_hi  <= !brdyc_n;","drive_hi  <= brdyc_n;"),
]
C=[
('m_gone_put','mem',"i_put = !gone[a[2]];","i_put = 1'b1;"),
('m_gone_d','mem',"else if (!gone[a[2]]) begin\n                d_lock","else begin\n                d_lock"),
('m_shared','mem',"!wb || shared[a[2]] ? SHR","!wb ? SHR"),
('m_coming','mem',"|| (coming[sn.a[0]] && !gone[sn.a[0]])",""),
('m_coming2','mem',"if (job == J_CODE && second) coming[1] = 1'b1;",""),
('m_beside','mem',"if (sn.a[26:1] != a[28:3]) coming","if (1'b0) coming"),
('m_which','mem',"if (coming[i] && sn.a[0] == (i != 0))","if (coming[i])"),
('m_whit','mem',"assign w_hit  = st == WBACK && wbuf_a == sn.a;","assign w_hit  = 1'b0;"),
('m_whit_twice','mem',"WBACK: if (p_ready || (sn.v && w_hit))","WBACK: if (p_ready)"),
('m_still','mem',"assign still = sn.v && (st inside {SNOOP, FLUSH, EVICT, SCAN});","assign still = 1'b0;"),
('m_denied_gone','mem',"        (st == EVICT && gone[a[2]]));","        1'b0);"),
('m_early','mem',"(r.early || (!first && ken))","1'b1"),
('m_early_never','mem',"(r.early || (!first && ken))","1'b0"),
('m_look_mod','mem',"if (look && d_state != MOD) looked","if (look) looked"),
('m_inv_shr','mem',"d_new  = sn.inv ? INV : SHR;","d_new  = INV;"),
('m_inv_code','mem',"i_inv  = sn.inv;","i_inv  = 1'b1;"),
('m_pcd','mem',"if (cd) p.pcd = 1'b1;",""),
('m_be','mem',"be    <= l_be;",""),
('l_ordered','lsu',"!d_lock && ordered;","!d_lock;"),
('l_be_split','lsu',"l_be  <= lbe;","l_be  <= 8'hff;"),
('biu_ew','biu',"assign ordered = ew_ok && wsingle","assign ordered = wsingle"),
('biu_w','biu',"assign ordered = ew_ok && wsingle == 2'b00;","assign ordered = ew_ok;"),
]
kind=sys.argv[1]; names=sys.argv[2:]
L=[(n,'biu',a,b) for n,a,b in B]+([(n,'pins',a,b) for n,a,b in P] if kind=='biu' else []) if kind!='core' else C
if names: L=[x for x in L if x[0] in names]
def run(m):
    n,f,a,b=m; d=f'{S}/mut6/{kind}_{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','formal','scripts','tb'): shutil.copytree(x,d+'/'+x)
    p=f'{d}/src/k6_{f}.sv'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work/formal',exist_ok=True)
    env={**os.environ}
    v=lambda t:subprocess.run(f'verilator --cc --exe --build -j 1 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O0 -y src --Mdir work/{t} --top-module tb_{t} src/k6_pkg.sv tb/tb_{t}.sv tb/{t}.cpp > work/b.log 2>&1',shell=True,cwd=d,env=env).returncode
    if kind=='proof':
        c=f'read_slang --threads 1 -D FORMAL --top k6_biu src/k6_pkg.sv src/k6_biu.sv formal/k6_biu_props.sv; hierarchy -check -auto-top; proc; flatten; opt_expr; delete -output w:cov %n; opt_clean -purge; async2sync; chformal -lower; opt -full; opt_clean; sat -set-assumes -verify -tempinduct -prove-asserts -seq 1 -maxsteps 1'
        r=subprocess.run([env['YOSYS'],'-Q','-p',c],cwd=d,capture_output=True,text=True,env=env); o=r.stdout+r.stderr
        res='MISSED' if 'proven: SUCCESS' in o else 'found' if 'proof did fail' in o else 'ERROR '+o[-300:]
    elif kind=='biu':
        if v('biu'): res='BUILD'
        else:
            r=None
            for sd in ('1','2'):
                try: r=subprocess.run(['work/biu/Vtb_biu',sd,'200000'],cwd=d,capture_output=True,text=True,timeout=100); o=r.stdout
                except subprocess.TimeoutExpired: o='error: timeout'; break
                if r.returncode: break
            e=[l for l in o.split('\n') if 'error' in l or 'not taken' in l]
            res='found: '+e[0] if e else 'MISSED' if r and not r.returncode else 'crash'
    else:
        if v('core'): res='BUILD'
        else:
            r=subprocess.run(['python3','tb/test_core.py','work/core/Vtb_core','1','60','rules'],cwd=d,capture_output=True,text=True,env=env)
            e=[l for l in r.stdout.split('\n') if l.startswith('rule ')]
            res='found: %d rules, %s'%(len(e),e[0][:90]) if e else 'MISSED' if 'PASS' in r.stdout else 'crash '+r.stderr[-200:]
    shutil.rmtree(d,ignore_errors=True)
    return n,res
with ThreadPoolExecutor(int(os.environ.get('J','4'))) as ex:
    for r in ex.map(run,L): print(*r,flush=True)
