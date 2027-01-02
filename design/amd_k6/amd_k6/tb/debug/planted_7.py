# Planted faults of step 7. Usage: see README.md in this folder
import sys,os,shutil,subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed
S=os.environ.get('S', os.path.abspath('work/planted'))
U='src/k6_mmx.sv'; P='src/k6_pkg.sv'; H='src/k6_sched.sv'; D='src/k6_decode.sv'; C='src/k6_core.sv'; F='src/k6_fpu.sv'
R='src/k6_regs.sv'; O='src/k6_opgen.sv'; E='src/k6_exec.sv'; K='ucode/k6.py'
L=[
('unchanged',U,'module k6_mmx','module k6_mmx'),
# the unit
('u_half',U,"op[25] ? {32'd0, src2[31:0]} : src2","src2"),
('u_add_sat_s',U,"r[9:7] inside {3'b000, 3'b111}","r[9:8] inside {2'b00, 2'b11}"),('u_add_sat_u',U,"r[8] ? 8'hff : r[7:0];","r[7:0];"),
('u_add16_neg',U,"r[17] ? 16'h0000 : r[16]","r[16]"),('u_add16_sat',U,"r[17] ? 16'h8000 : 16'h7fff","16'h7fff"),
('u_packsb',U,"x[15:7] inside {9'h000, 9'h1ff}","x[15:8] inside {8'h00, 8'hff}"),('u_packub',U,"x[15] ? 8'h00 : x[14:8]","x[14:8]"),
('u_packsw',U,"x[31:15] inside {17'h00000, 17'h1ffff}","x[31:16] inside {16'h0000, 16'hffff}"),
('u_gt_unsigned',U,"$signed(ab[i]) > $signed(bb[i])","ab[i] > bb[i]"),
('u_sra_clamp',U,"(out16 ? 4'd15 : n[3:0])","n[3:0]"),('u_sra32_clamp',U,"(out32 ? 5'd31 : n[4:0])","n[4:0]"),
('u_out16',U,"else if (!out16) shifted","else shifted"),('u_out32',U,"else if (!out32) shifted","else shifted"),('u_out64',U,"else if (!out64) shifted","else shifted"),
('u_count_high',U,"out64 = count[63:6] != 58'd0;","out64 = count[31:6] != 26'd0;"),
('u_imm_left',U,"assign left   = by_imm ? op[24]","assign left   = by_imm ? op[23]"),('u_neg',U,"code[2:0] inside {3'd0, 3'd1}","code[2:0] == 3'd0"),
('u_mulhi',U,"prod[i][31:16]","prod[i][30:15]"),('u_mcode',U,"case (mcode)","case (code)"),
# decoding and operations
('k_mul_one_clock',P,"return is_meu(op) && op[33:26] inside {8'hd5, 8'he5, 8'hf5};","return 1'b0;"),
('k_movq_reads_dst',P,"if (!(op[33:26] == 8'h6f)) begin","begin"),
('k_psraq',P,"(m[5:3] == 3'd4 && op != 8'h73)","m[5:3] == 3'd4"),('k_imm_mem',P,"return m[7:6] == 2'b11 && (m[5:3]","return (m[5:3]"),
('k_em_size',P,"e.op    = {ID_FP, 1'b1, 8'h6f, 1'b1, 25'd0};","e.op    = {ID_FP, 1'b1, 8'h6f, 1'b0, 25'd0};"),
('o_punpckl8',O,"op inside {[8'h60:8'h62]} ? F4 : F8","F8"),
('d_emms_na',D,"x_na   = (mm0 || is_esc(f0, op0)) && fpu_na","x_na   = (is_mmx(f0, op0) || is_esc(f0, op0)) && fpu_na"),
('d_emms_ud',D,"x_ud   = mm0 && mmx_ud;","x_ud   = is_mmx(f0, op0) && mmx_ud;"),
('d_emms_err',D,"waits  = mm0 ||","waits  = is_mmx(f0, op0) ||"),
('d_plain',D,"plain = (is_esc(f0, op0) || is_mmx(f0, op0)) && cls0 == SHORT","plain = is_esc(f0, op0) && cls0 == SHORT"),
('d_two',D,"assign v_two   = f0 && !plain;","assign v_two   = f0;"),
# scheduler and registers
('h_load4_hi',H,"assign l_hi = lu2_op[35:32] == M_LDM && lu2_op[23:22] == F4 ? 32'd0 :","assign l_hi ="),
('h_miss4_hi',H,"assign m_hi = lm_op[35:32] == M_LDM && lm_op[23:22] == F4 ? 32'd0 :","assign m_hi ="),
('h_mul_early',H,"(x1[i] && !mul[i]) || x2[i]","x1[i] || x2[i]"),('h_mul_fwd',H,"val[i]  = x2[i] ? mul_res[31:0] :","val[i]  ="),
('h_mul_fwdh',H,"valh[i] = x2[i] ? mul_res[63:32] :","valh[i] ="),
('h_storeh',H,"su2_op[35:32] == M_STM ? {oph4, opv[4]}","su2_op[35:32] == M_STM ? {rdh[4], opv[4]}"),
('h_x_fwd_a',H,"{x1_ah, x1_bh} <= {oph5, oph6};","{x1_ah, x1_bh} <= {rdh[5], oph6};"),('h_x_fwd_b',H,"{x1_ah, x1_bh} <= {oph5, oph6};","{x1_ah, x1_bh} <= {oph5, rdh[6]};"),
('h_touch_commit',H,"(commit && take[k] && e[23 - k].mm) || ",""),
('h_touch_fault',H,"(commit && take[k] && e[23 - k].mm)","(commit && e[23 - k].mm)"),
('r_t_upper',R,"rdh[i] = ra[i] == T1 ? h1 : ra[i] == T2 ? h2 : 32'd0;","rdh[i] = 32'd0;"),

# the floating-point unit and the core
('f_tags',F,"if (mm_touch) {st.top, st.emp} <= '0;","if (mm_touch) st.top <= '0;"),('f_tos',F,"if (mm_touch) {st.top, st.emp} <= '0;","if (mm_touch) st.emp <= '0;"),
('f_exp',F,"{16'hffff, mm_wd[k]}","{rf[mm_wa[k]][79:64], mm_wd[k]}"),
('f_emms_tos',F,"                    st_n.top = 3'd0;\n",""),
('c_wait_x87',C,"(mmx_ins && (!settled || (kill && !fp_idle)))","1'b0"),
('c_wait_kill',C,"(mmx_ins && (!settled || (kill && !fp_idle)))","(mmx_ins && !settled)"),
('c_wait_mm',C,"(x87_ins && mm_busy)","1'b0"),
('c_ud',C,".mmx_ud(em)",".mmx_ud(1'b0)"),
('x_emms',K,"r.fp(FI_EMMS)\n","pass\n"),
]
names=sys.argv[1:]
bad=[m[0] for m in L if open(m[1]).read().count(m[2])!=1]
if bad: print('not applicable',bad)
if 'CHECK' in os.environ: sys.exit()
if names: L=[m for m in L if m[0] in names]
SNAP=S+'/snap7'
shutil.rmtree(SNAP,ignore_errors=True)
for x in ('src','ucode','tb'): shutil.copytree(x,SNAP+'/'+x)
W=int(os.environ.get('W','4'))
def run(m):
    n,f,a,b=m; d=f'{S}/mut7/{n}'; shutil.rmtree(d,ignore_errors=True)
    for x in ('src','ucode','tb'): shutil.copytree(SNAP+'/'+x,d+'/'+x)
    p=f'{d}/{f}'; s=open(p).read()
    if s.count(a)!=1: return n,'NOT APPLICABLE %d'%s.count(a)
    open(p,'w').write(s.replace(a,b)); os.makedirs(d+'/work',exist_ok=True)
    def sh(c,t=600): return subprocess.run(c,shell=True,cwd=d,capture_output=True,text=True,timeout=t)
    V='OBJCACHE=ccache verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" -y src --Mdir work/%s --top-module tb_%s src/k6_pkg.sv tb/tb_%s.sv tb/%s.cpp > work/b.log 2>&1'
    res=''
    if f==U or n=='unchanged':
        if sh(V%(('mmx',)*4)).returncode: return n,'BUILD'
        r=sh('work/mmx/Vtb_mmx 1 1000000',120)
        if r.returncode: res='unit: '+(r.stdout.strip().split('\n') or [''])[0][:120]
    if not res and (f!=U or n=='unchanged'):
        if f==K:
            r=sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
            if r.returncode: return n,'ASSEMBLER '+r.stderr[-100:]
        for t in ('core','exec'):
            if sh(V%((t,)*4)).returncode: return n,'BUILD'
        for name,c in (('pins','test_pins.py work/core/Vtb_core "mmx.*" "ferr*" "smc*" "db.*"'),('timing','test_exec.py work/exec/Vtb_exec 1 10 timing'),
                       ('mmx','test_x87.py work/core/Vtb_core 1 100 --mmx'),('mmx2','test_x87.py work/core/Vtb_core 2 200 --mmx')):
            try: r=sh('python3 tb/'+c,900)
            except subprocess.TimeoutExpired: res=name+' timeout'; break
            if r.returncode:
                o=[l for l in r.stdout.split('\n') if l]; res='%s: %s'%(name,(o[0] if o else r.stderr[-100:])[:120]); break
    if n!='unchanged': shutil.rmtree(d,ignore_errors=True)
    return n,res or 'MISSED'
with ThreadPoolExecutor(W) as ex:
    if not names or 'unchanged' in names: print(*run(L[0]),flush=True); L=L[1:]
    for r in as_completed([ex.submit(run,m) for m in L]): print(*r.result(),flush=True)
print('END')
