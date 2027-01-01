#!/usr/bin/env python3
"""Breaks the RTL on purpose and reports which test notices: deliberate_errors.py [JOBS [INDEX ...]]

Every line must end in "caught"; the last entry changes nothing and must say "escaped".
Each error works on its own copy under work/errors. New logic gets new entries here.
"""
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

P = Path(__file__).resolve().parent.parent
VB = "verilator --binary -j 1 -O3 --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps "
ENGINE = "src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv tb/tb_ooo.sv"
# Tests: B tb_mob; F tb_fetch; O tb_ooo, then the core; S tb_ooo with five station entries; C the core; M tb_mmu; P programs with paging; E programs with exceptions; R real-mode segment programs; X x87 programs; T tb_fpx; L tb_l2; Q bus proof; A L2 admission proof.  File, old text, new text, meaning
ERRORS = [
    ('F', 'p6_fetch', '(!v2 || go3);', "1'b1;", 'chunk overwritten in IFU1'),
    ('F', 'p6_fetch', 'v1 && !go2 ? la1 : pc', 'pc', 'predictor answers for the next chunk while waiting'),
    ('F', 'p6_fetch', 'if (jump1) begin pc <= bp_tgt; v1 <= 0; end', 'if (jump1) begin pc <= bp_tgt; end', 'chunk behind a predicted jump kept'),
    ('F', 'p6_fetch', 'if (go || stop) ld_n <= 0;', 'if (stop) ld_n <= 0;', 'ID0 survives a restart'),
    ('F', 'p6_fetch', "fresh <= 1; pfx <= '0; end\n        if (stop)", 'fresh <= 1; end\n        if (stop)', 'prefixes survive a restart'),
    ('F', 'p6_fetch', 'ldn.la0 = pfx.n != 0 ? pla : ldn.la;', 'ldn.la0 = ldn.la;', 'start behind the prefixes'),
    ('F', 'p6_fetch', 'fix_la = ldn.la0;', 'fix_la = ldn.la;', 'repeats without the prefixes'),
    ('F', 'p6_fetch', 'assign fit[2] = fit[1] && en[2] <= va', 'assign fit[2] = fit[1]', 'third instruction not complete'),
    ('F', 'p6_fetch', 'if (!ld_go) begin drop = 0; off_n = off;', 'if (!ld_go) begin drop = 0;', 'offset moves while ID0 waits'),
    ('F', 'p6_fetch', 'one = pfx.n == 14', 'one = pfx.n == 13', 'too long refused one prefix early or late'),
    ('F', 'p6_fetch', ".pf(g == 0 ? ld.pfx : '0)", '.pf(ld.pfx)', 'prefixes on all three'),
    ('F', 'p6_len', 'x.more = x.p && pre(b[1]);', 'x.more = 0;', 'second prefix not seen'),
    ('F', 'p6_len', "as = b[0] == 8'h67 ? !d32 : as_i;", 'as = as_i;', 'address size prefix ignored'),
    ('C', 'p6_front', "inn = rd ? {2'b0, hold} : dgo ? stay :", "inn = rd ? {2'b0, hold} :", 'wrong instructions accepted beside the restart'),
    ('C', 'p6_front', 'ms_v <= 0; ms_it <= 0; dgo <= 0; df <= go_df;', 'ms_v <= 0; ms_it <= 0; df <= go_df;', 'restart of a cancelled branch'),
    ('C', 'p6_rob', 'if (w[k].v && w[k].tag == s_at[i]) begin s_ar[i] = 1; x = w[k].d; end', 'if (0) begin end', 'no bypass from ROB wb, operand a'),
    ('C', 'p6_rob', 'if (w[k].v && w[k].tag == s_ft[i]) begin s_fr[i] = 1; s_f[i] = w[k].f; end', 'if (0) begin end', 'no bypass from ROB wb, flags'),
    ('O', 'p6_rob', 'if (clear || !rst_n) begin for (int k = 0; k < 3; k++) w[k].v <= 0; w_fin <= 0; end', 'if (!rst_n) begin for (int k = 0; k < 3; k++) w[k].v <= 0; w_fin <= 0; end', 'results of cancelled work written after a clear'),
    ('C', 'p6_icache', 'bw <= rw;', 'bw <= 0;', 'always the same way replaced'),
    ('S', 'p6_rs', '(cand[p] & older[e]) == 0', "(cand[p] & older[e] & RS_N'(3)) == 0", 'several leave at once'),
    ('S', 'p6_rs', 'older[e][slot[i]] <= 0;', 'begin end', 'a new entry stays older'),
    ('S', 'p6_rs', "older[slot[i]] <= '1;", "older[slot[i]] <= '0;", 'no entry older'),
    ('S', 'p6_rs', 'want[0] ? place[1] : place[0]', 'place[1]', 'second place without a first'),
    ('S', 'p6_rs', "place[2'(want[0]) + 2'(want[1])]", 'place[2]', 'third place without the others'),
    ('S', 'p6_rs', "<= 6'(RS_N);", "<= 6'(RS_N + 1);", 'one more than fits'),
    ('M', 'p6_mmu', "(!user || us) && (!wr || rw || (!user && !sys.wp))", "(!user || us) && (!wr || rw)", 'CR0.WP ignored'),
    ('M', 'p6_mmu', "return (!user || us) &&", "return", 'supervisor pages open to user mode'),
    ('M', 'p6_mmu', "&& (!wr || ds_d[k])) ||", ") ||", 'store through a clean TLB entry'),
    ('M', 'p6_mmu', "if (done && fails && curold && !stale)", "if (done && fails && !stale)", 'fault reported for a speculative walk'),
    ('M', 'p6_mmu', "d_old[k] && dfp ==", "dfp ==", 'fault handed to a younger request'),
    ('M', 'p6_mmu', "if (miss[k] && !(p[k].v && p[k].old && !in[k].old))", "if (miss[k])", 'the oldest request displaced'),
    ('M', 'p6_mmu', "assign fill_d = leaf[6] || wr;", "assign fill_d = 1'b1;", 'every entry filled as dirty'),
    ('M', 'p6_mmu', "assign fill_g = sys.pge && leaf[8];", "assign fill_g = leaf[8];", 'global without CR4.PGE'),
    ('M', 'p6_mmu', "wpte[1], wr) && (!wr || curold) &&", "wpte[1], wr) &&", 'dirty bit set for a speculative store'),
    ('M', 'p6_mmu', "if (!same) st <= W_PDE;\n                else begin pte[5]", "if (0) st <= W_PDE;\n                else begin pte[5]", 'changed entry not read again'),
    ('M', 'p6_mmu', "present = rs || ", "present = ", 'reserved bit reports not present'),
    ('M', 'p6_mmu', "pdv <= 0; if (st", "if (st", 'PDPTE registers kept after CR3 is written'),
    ('M', 'p6_tlb', "if (flush && !e[s][w].g)", "if (flush)", 'global entries flushed'),
    ('M', 'p6_tlb', "return a[31:22] == b[31:22] && (!pae || a[21] == b[21]);", "return a[31:22] == b[31:22];", '2 MB pages taken for 4 MB'),
    ('P', 'p6_mob', "t_old[0] = lb[m2i].tag == head && !senior_any;", "t_old[0] = lb[m2i].tag == head;", 'walk ahead of a retired store, load'),
    ('B', 'p6_mob', "!fgo && !(cgo && chit) &&", "!fgo &&", 'walker writes in the clock of a commit'),
    ('P', 'p6_mob', "if (sb[e].v && sb[e].go && !(q1v && q1i == e))", "if (sb[e].v && sb[e].go && !(q1v && q1i == e) && !qv)", 'youngest waiting store dispatched first'),
    ('P', 'p6_core', ".i_old(!sbusy && empty && front_empty && fetch_empty && sb_empty)", ".i_old(!sbusy && empty)", 'fetch fault ahead of older instructions'),
    ('P', 'p6_core', "fcr2 = rt_u[0].port == P_NONE ? i_cr2 : d_cr2;", "fcr2 = d_cr2;", 'CR2 of a fetch fault'),
    ('E', 'p6_sys', 'return v == 8 || (v >= 10 && v <= 14) || v == 17;', 'return v == 8 || (v >= 10 && v <= 13) || v == 17;', 'no error code for a page fault'),
    ('E', 'p6_sys', 'if (!swi && !hw && vec != 8) pword[16] = 1;', 'pword[16] = 0;', 'RF not set for faults'),
    ('E', 'p6_sys', '4: pword = swi ? rnext : reip;', '4: pword = reip;', 'INT n returns to itself'),
    ('E', 'p6_sys', 'else if (swi && mrd[46:45] < cpl)', 'else if (swi && mrd[46:45] < cpl && 0)', 'gate DPL not checked'),
    ('E', 'p6_sys', "else if (!mrd[47]) `RAISE(8'd11, {21'b0", "else if (0) `RAISE(8'd11, {21'b0", 'gate presence not checked'),
    ('E', 'p6_sys', "if ({8'b0, vec, 3'b111} > {3'b0, idt_limit})", 'if (0)', 'IDT limit not checked'),
    ('E', 'p6_sys', 'begin vec <= 8; err <= 0; end', 'begin vec <= v; err <= e; end', 'no double fault'),
    ('E', 'p6_sys', 'if (!gate[40]) ifl <= 0;', 'ifl <= 0;', 'trap gate clears IF'),
    ('E', 'p6_sys', 'inner <= 1; st <= TSSR;', 'inner <= 0; st <= ACC1;', 'no stack switch'),
    ('E', 'p6_sys', 'if (!csd[40]) `ACCESS', 'if (0) `ACCESS', 'accessed bit not set on delivery'),
    ('E', 'p6_sys', 'if (cpl <= iopl) ifl <= nfl[9];', 'ifl <= nfl[9];', 'IRET changes IF at level 3'),
    ('E', 'p6_sys', 'fl_we = 1;\n', 'fl_we = 0;\n', 'IRET leaves the flags'),
    ('E', 'p6_sys', 'sel[2] <= nss; base[2] <= dbase(ssd); ss32 <= ssd[54];', 'ss32 <= ssd[54];', 'IRET keeps the stack segment'),
    ('E', 'p6_sys', 'if (cpl > iopl) begin', 'if (0) begin', 'CLI allowed at level 3'),
    ('E', 'p6_sys', 'end else if (sop inside {[SY_MOVTCR:SY_LTR]} && cpl != 0) begin', 'end else if (0) begin', 'privileged instructions not checked'),
    ('E', 'p6_sys', 'tlb_inv <= 1;', 'tlb_inv <= 0;', 'INVLPG does nothing'),
    ('E', 'p6_sys', 'DRAIN: if (sb_empty)', 'DRAIN: if (1)', 'stores not drained first'),
    ('E', 'p6_sys', 'assign intr_req = intr && ifl;', 'assign intr_req = intr;', 'INTR with IF clear'),
    ('E', 'p6_sys', 'if (sop == SY_STI && !ifl) sti_shadow <= 1;', 'if (0) sti_shadow <= 1;', 'no shadow after STI'),
    ('E', 'p6_sys', 'assign nmi_req = nmi_pend && !nmi_blk;', 'assign nmi_req = nmi_pend;', 'NMI inside NMI'),
    ('E', 'p6_sys', 'nmi_blk <= 0;\n                    // What', 'nmi_blk <= nmi_blk;\n                    // What', 'IRET does not unblock NMI'),
    ('E', 'p6_sys', '!swi && !hw && vec != 8', '!swi && vec != 8', 'RF set for an interrupt'),
    ('E', 'p6_sys', 'perr <= !swi && !hw && has_err(vec);', 'perr <= !swi && has_err(vec);', 'error code for an interrupt'),
    ('E', 'p6_sys', 'else st <= HALT;', "else begin st <= SHUT; stop_vector <= 32'h200; end", 'HLT does not wait'),
    ('E', 'p6_core', '.go(go || fault || at_boundary || stopped || sbusy)', '.go(go || fault || stopped || sbusy)', 'front end not flushed by an interrupt'),
    ('O', 'p6_rob', 'if (shadow && i != 0 && rt_u[i-1].last) stop = 1;', 'if (0) stop = 1;', 'shadow ignored at retirement'),
    ('E', 'p6_sys', 'if (s != 1 && s != 2 && !sconf[s] && sdpl[s] < ncpl)', 'if (0)', 'no nulling on an outward return'),
    ('E', 'p6_sys', '(!(mrd[43] && mrd[42]) && (nsel[1:0] > mrd[46:45] || cpl > mrd[46:45])))', "1'b0)", 'data segment privilege not checked'),
    ('E', 'p6_sys', '(mrd[43] && !mrd[41]) ||', '', 'execute-only code loaded as data'),
    ('E', 'p6_sys', "else if (!mrd[47]) `RAISE(tgt == 2 ? 8'd12 : 8'd11", "else if (0) `RAISE(tgt == 2 ? 8'd12 : 8'd11", 'presence of a data segment not checked'),
    ('E', 'p6_sys', 'if (tgt == 2) sti_shadow <= 1;', 'if (0) sti_shadow <= 1;', 'no shadow after MOV SS'),
    ('E', 'p6_sys', "else if (!mrd[40]) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:41], 1'b1}, 1'b1, SEGC)", "else if (0) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:41], 1'b1}, 1'b1, SEGC)", 'accessed bit not set on a load'),
    ('R', 'p6_sys', 'if (st == SEGC && sop == SY_POPSR) begin reg_we = 1; reg_d = spv(osize); end', '', 'POP of a segment register keeps ESP'),
    ('R', 'p6_sys', 'reg_d = t0; reg_w16 = !wide; end', 'reg_d = t0; end', 'LDS with 16 bits writes 32'),
    ('R', 'p6_sys', "nesp <= spv(32'd0 - osize - osize);", 'nesp <= esp;', 'far CALL keeps ESP'),
    ('R', 'p6_sys', '(sop == SY_IRET ? osize : rimm)); st <= RET;', "(sop == SY_IRET ? osize : 32'd0)); st <= RET;", 'RETF drops no arguments'),
    ('R', 'p6_sys', "return base[2] + (ss32 ? a : {16'b0, a[15:0]});", 'return base[2] + a;', '16-bit stack not wrapped'),
    ('E', 'p6_core', 'if (wr ? !a[1] : !a[0]) return 1;', 'if (!a[0]) return 1;', 'write to a read-only segment'),
    ('E', 'p6_core', 'if (a[2]) return', 'if (0) return', 'expand-down taken as expand-up'),
    ('E', 'p6_core', 'return o > l || last > l;', 'return o > l;', 'limit checked for the first byte only'),
    ('E', 'p6_core', "rt_u[0].seg == 3'd2 ? 10'd12 : 10'd13", "10'd13", '#GP where #SS belongs'),
    ('E', 'p6_mob', 'assign xflt = t_fault | sbad;', 'assign xflt = t_fault;', 'violation lets the access through'),
    ('E', 'p6_sys', 'sconf[tgt] <= 0; slim[tgt] <= 0; sattr[tgt] <= 0; end', 'sconf[tgt] <= 0; end', 'a null load keeps limit and rights'),
    ('R', 'p6_sys', 'tf <= 0; ifl <= 0; eflh[4] <= 0;', 'tf <= 0; eflh[4] <= 0;', 'IF stays set in a real-mode handler'),
    ('R', 'p6_sys', 'sel[1], swi ? rnext[15:0] : reip[15:0]}', 'sel[1], reip[15:0]}', 'real-mode INT returns to itself'),
    ('R', 'p6_sys', "gate <= mrd; nesp <= spv(32'hfffffffa);", 'gate <= mrd; nesp <= esp;', 'real-mode interrupt keeps SP'),
    ('R', 'p6_sys', '(sop == SY_IRET ? osize : rimm)', 'rimm', 'real-mode IRET leaves the flags word'),
    ('R', 'p6_sys', 'if (cpl <= iopl) ifl <= t0[9];', '', 'POPF leaves IF'),
    ('R', 'p6_sys', 'reg_we = 1; reg_d = spv(osize); fl_we = 1;', 'reg_d = spv(osize); fl_we = 1;', 'POPF keeps SP'),
    ('X', 'p6_front', 'dgo <= 0; df <= go_df; fps <= go_fps; end', 'dgo <= 0; df <= go_df; end', 'x87 stack not restored after a misprediction'),
    ('X', 'p6_front', '.df_n(dfs[2]), .fps(fps0),', '.df_n(dfs[2]), .fps(fps),', 'second decoder sees the old stack'),
    ('X', 'p6_pkg', 'n.map[s.top] = s.map[o]; n.map[o] = s.map[s.top];', '', 'FXCH does not exchange'),
    ('X', 'p6_xlat', 'rev = x.rg[2] && (x.rg[0] != to_i);', 'rev = x.rg[2] && x.rg[0];', 'FSUBR and FDIVR reversed for ST(i)'),
    ('X', 'p6_port0', "if (fop == FX_ILD) fa = {16'b0, {32{e.a[31]}}, e.a[31:0]};", '', 'FILD not sign extended'),
    ('X', 'p6_port0', 'if (e.v && fp) go = fready && !mbusy && !dbusy;', 'if (e.v && fp) go = !mbusy && !dbusy;', 'x87 operation leaves before the unit takes it'),
    ('X', 'p6_port0', 'if (e.v && mul) go = !fbusy;', 'if (e.v && mul) go = 1;', 'integer multiply meets an x87 result'),
    ('X', 'p6_rob', 'rt_u[i].op[4:0] == FX_XAM) s[2:0] = rob[rt_tag[i]].fx[2:0];', "rt_u[i].op[4:0] == FX_XAM || 1'b1) s[2:0] = rob[rt_tag[i]].fx[2:0];", 'condition codes lost by the next operation'),
    ('X', 'p6_sys', "else if (sop == 0 && sf == SX_FLDCW) fcw <= (t0[15:0] & 16'h1f3f) | 16'h0040;", 'else if (sop == 0 && sf == SX_FLDCW) ;', 'FLDCW ignored'),
    ('X', 'p6_core', "if (fsw_init) begin fps.top <= 0; fps.empty <= 8'hff; end", '', 'FNINIT leaves the stack'),
    ('T', 'p6_fpx', '(is != I_IDLE && killed[itag])', "1'b0", 'cancelled divide goes on'),
    ('T', 'p6_fpx', 'if (killed[s2.tag]) begin s3.v <= 0; m4.v <= 0; end', '', 'cancelled operation leaves the second stage'),
    ('X', 'p6_port0', "if (comi[ftag]) wb.f = {2'b0, fcc[2], 1'b0, fcc[1], fcc[0]};", '', 'FCOMI leaves the flags'),
    ('X', 'p6_port0', 'fa = cond(e.u.imm[3:0], e.f) ? e.b : e.a;', 'fa = e.b;', 'FCMOV always moves'),
    ('X', 'p6_port0', 'fa = {e.b[15:0], e.a[63:0]};', 'fa = {e.a[15:0], e.a[63:0]};', 'FLD m80 takes the wrong exponent'),
    ('X', 'p6_port0', "fa = {64'b0, e.a[79:64]};", "fa = {64'b0, e.a[63:48]};", 'FSTP m80 stores the wrong upper part'),
    ('X', 'p6_urom', "SXD(EA(P_LD, '{FT0, Z1}, Z1)), CV(FX_ILD, '{FT1, Z0}, '{FT0, Z0}), FP(NO0,", "EA(P_LD, '{FT0, Z1}, Z1), CV(FX_ILD, '{FT1, Z0}, '{FT0, Z0}), FP(NO0,", 'FICOM of 16 bits not sign extended'),
    ('X', 'p6_rob', '|| rt_u[i].op[4:0] == FX_XAM) s[2:0]', ') s[2:0]', 'FXAM result not kept'),
    ('E', 'p6_sys', "`ACCESS(fea, 4'd2,", "`ACCESS(t0, 4'd2,", 'FNSTSW to memory ignores the segment'),
    ('X', 'p6_front', 'if (ok[0] && !more) fps <= fps0;', 'if (ok[0]) fps <= fps0;', 'stack moved by each line of FSTP m80'),
    ('T', 'p6_fpx', "else if (a[78:64] == 0) n1.s.cc = a[63:0] == 0 ? 3'b100 : 3'b110;", "else if (a[78:64] == 0) n1.s.cc = 3'b100;", 'FXAM takes denormals for zeros'),
    ('T', 'p6_fpx', 'ie = op == FX_COM || op == FX_COMI ||', 'ie = op == FX_COM ||', 'FCOMI accepts a quiet NaN'),
    ('X', 'p6_sys', "ftw[{fi, 1'b0} +: 2] <= fps.empty[fi] ? 2'b11 : tag_of(frd);", "ftw[{fi, 1'b0} +: 2] <= fps.empty[fi] ? 2'b11 : 2'd0;", 'tag word calls every register valid'),
    ('X', 'p6_sys', "else if (fall) fcw <= 16'h037f;", "else if (0) fcw <= 16'h037f;", 'FNSAVE keeps the control word'),
    ('X', 'p6_sys', 'if (st == FEND && !fload && fall) fsw_init = 1;', '', 'FNSAVE does not initialize'),
    ('X', 'p6_sys', 'assign fsw_we = st == FEND && fload;', 'assign fsw_we = 0;', 'FLDENV keeps the status word'),
    ('X', 'p6_sys', 'assign fps_we = st == FEND && fload;', 'assign fps_we = 0;', 'FLDENV keeps TOP and the tags'),
    ('X', 'p6_sys', '(fload ? nsw[13:11] : fps.top) + fi', 'fps.top + fi', 'FRSTOR places registers by the old TOP'),
    ('X', 'p6_sys', "(wide ? 32'd28 : 32'd14)", "32'd28", '16-bit state has the 32-bit layout'),
    ('X', 'p6_pkg', "FA_INC: n.top = s.top + 3'd1;", 'FA_INC: ;', 'FINCSTP does nothing'),
    ('X', 'p6_pkg', 'FA_FREE: n.empty[o] = 1;', 'FA_FREE: ;', 'FFREE does nothing'),
    ('L', 'p6_l2', '!(wbv && wbpa == mh[m].pa[35:5])', "1'b1", 'read passes the write back of its line'),
    ('L', 'p6_l2', 'if (sn_hitm) begin merge <= 1; line <= sn_d; end', '', 'instructions fetched past newer data'),
    ('L', 'p6_l2', 'else if (own && code[set][hw]) begin', 'else if (0) begin', 'owned line stays in the instruction cache'),
    ('L', 'p6_l2', 'if (vs != I && code[set][vw]) begin', 'if (0) begin', 'evicted code stays in the instruction cache'),
    ('L', 'p6_l2', 'if (wbv && wbpa == a[35:5]) wbv <= 0;', '', 'stale write back after a snoop'),
    ('L', 'p6_l2', 'assign clash_hw = wv && wset == set && wway == hw;', 'assign clash_hw = 0;', 'hit reads a line that is being written'),
    ('L', 'p6_l2', 'assign clash_vw = wv && wset == set && wway == vw;', 'assign clash_vw = 0;', 'place given away while it is written'),
    ('L', 'p6_l2', 'RDV: if (!stall && !clash_way)', 'RDV: if (!clash_way)', 'victim read over a waiting chunk'),
    ('L', 'p6_l2', 'assign rs_shared = fdata ? brs_shared && !mh[brs_id].own : sv_shared;', "assign rs_shared = fdata ? 1'b0 : sv_shared;", 'shared line filled as exclusive'),
    ('B', 'p6_mob', 'if (sn_v && ew && ewa == sn_pa) ew <= 0;', 'if (sn_v && sn_inv && ew && ewa == sn_pa) ew <= 0;', 'eviction stays after a snoop took its data'),
    ("Q", "p6_bus", "if (retry != 7 && credits < 3'(IOQ))", "if (retry != 7)", "deferred failure exceeds queue depth"),
    ("Q", "p6_bus", "if (data_v && data_ready)", "if (data_v)", "data beat lost on stall"),
    ("Q", "p6_bus", "else if (grant) begin", "else begin", "address withdrawn before grant"),
    ("Q", "p6_bus", "phase[brq_id] == FREE", "phase[brq_id] inside {FREE, DEFERRED}", "deferred tag reused"),
    ("L", "p6_l2", "hit || l1_hit || merge", "hit || merge", "clean L1 snoop reports a miss"),
    ("Q", "p6_bus", "if (response == 1) phase[rid] <= QUEUED;", "", "retry left waiting for data"),
    ("Q", "p6_bus", "address[rid][4:3] ^ count[rid]", "count[rid]", "critical word offset ignored"),
    ("Q", "p6_bus", "assign brs_shared = shared_line;", "assign brs_shared = 0;", "shared fill becomes exclusive"),
    ("Q", "p6_bus", "count[rid] <= count[rid] + 1;", "count[rid] <= count[rid] + 2;", "skipped fill beat"),
    ("Q", "p6_bus", "assign brs_id = rid;", "assign brs_id = active;", "response sent to issuing tag"),
    ("Q", "p6_bus", "choose(QUEUED, issue_first)", "choose(QUEUED, 0)", "fixed read priority starves fetch"),
    ("Q", "p6_bus", "choose(REISSUE, credit_first)", "choose(REISSUE, 0)", "fixed priority for deferred credits"),
    ("A", "p6_l2", "fetch_due || (!free_d && !free_ev)", "!free_d && !free_ev", "data always wins lookup"),
    ("A", "p6_l2", "miss_due || !brq_v", "!brq_v", "data always wins bus admission"),
    ("A", "p6_l2", " && !(wbv && wbpa == mh[4].pa[35:5])", "", "fetch bypasses pending writeback"),
    ("C", "p6_core", "module p6_core", "module p6_core", "CONTROL, nothing changed"),
]


def one(i):
    unit, name, old, new, what = ERRORS[i]
    d = P / "work" / "errors" / str(i)
    shutil.rmtree(d, ignore_errors=True)
    (d / "work" / "prog").mkdir(parents=True)
    for q in ("src", "tb", "scripts"):
        shutil.copytree(P / q, d / q)
    f = d / "src" / f"{name}.sv"
    text = f.read_text()
    if old not in text:
        return f"{i} {name} {what}: NOT APPLIED, the text is gone"
    f.write_text(text.replace(old, new, 1))

    def sh(c):
        return subprocess.run(c, shell=True, cwd=d, capture_output=True, text=True, timeout=600)

    def block(build, run, seeds):
        if sh(VB + build).returncode:
            return "DOES NOT BUILD"
        for k in range(1, seeds + 1):
            if "PASS" not in sh(run.format(k)).stdout:
                return f"caught by {run.split('/')[-1].split()[0]} seed {k}"
        return None

    def core():
        if sh("JOBS=2 bash scripts/build_core.sh core").returncode:
            return "DOES NOT BUILD"
        for k in range(1, 17):
            if sh(f"python tb/gen_p6.py {k} 1500 {32 if k % 2 else 16} p.bin && timeout 60 work/core/lockstep {'-r 3' if k % 4 < 2 else ''} p.bin").returncode:
                return f"caught by program {k}"
        if sh("JOBS=2 bash scripts/build_core.sh nol2 -GL2=0").returncode:
            return "DOES NOT BUILD"
        r = sh("python tb/test_front.py work/nol2/lockstep work/front")
        if r.returncode:
            return "caught by test_front: " + "; ".join(l for l in r.stdout.splitlines() if "FAIL" in l)[:200]
        return None

    r = None
    if unit in ("Q", "A"):
        target = "bus" if unit == "Q" else "l2_admit"
        shutil.copytree(P / "formal", d / "formal")
        proof = sh(f"bash scripts/prove_{target}.sh")
        if proof.returncode:
            # A broken toolchain or syntax error is not a counterexample.
            logs = (d / "work" / "formal").glob("bus-*.log" if unit == "Q" else "l2-admit.log")
            r = f"caught by {target} proof" if any("proof did fail" in log.read_text() for log in logs) else "PROOF ERROR"
    if unit == "F":
        r = block("--top-module tb_fetch --Mdir work/fetch src/p6_pkg.sv src/p6_len.sv src/p6_predec.sv src/p6_fetch.sv tb/p6_predec_ref.sv tb/tb_fetch.sv",
                  "timeout 60 work/fetch/Vtb_fetch +seed={}", 4)
    if unit in "OS":
        r = block(f"--top-module tb_ooo --Mdir work/ooo {'-GRS_N=5' if unit == 'S' else ''} {ENGINE}", "timeout 100 work/ooo/Vtb_ooo +seed={} +n=300000", 4)
    if unit == "M":
        r = block("--top-module tb_mmu --Mdir work/mmu src/p6_pkg.sv src/p6_tlb.sv src/p6_mmu.sv tb/tb_mmu.sv", "timeout 100 work/mmu/Vtb_mmu +seed={}", 3)
    if unit == "B":
        r = block("--top-module tb_mob --Mdir work/mob src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv src/p6_mob.sv tb/tb_mob.sv",
                  "timeout 100 work/mob/Vtb_mob +seed={} +n=200000", 4)
        r = r or block("--top-module tb_mob --Mdir work/mob src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv src/p6_mob.sv tb/tb_mob.sv",
                       "timeout 100 work/mob/Vtb_mob +seed={} +n=200000 +agent", 4)
    if unit == "P":
        if sh("JOBS=2 bash scripts/build_core.sh core").returncode:
            r = "DOES NOT BUILD"
        elif sh("JOBS=1 bash tb/test_paging.sh work/core/lockstep 8").returncode:
            r = "caught by test_paging"
    if unit == "E":
        if sh("JOBS=2 bash scripts/build_core.sh core").returncode:
            r = "DOES NOT BUILD"
        elif sh("JOBS=1 bash tb/test_exc.sh work/core/lockstep 8").returncode:
            r = "caught by test_exc"
    if unit == "R":
        if sh("JOBS=2 bash scripts/build_core.sh core").returncode:
            r = "DOES NOT BUILD"
        elif sh("JOBS=1 bash tb/test_real.sh work/core/lockstep 16").returncode:
            r = "caught by test_real"
    if unit == "L":
        for sets in ("4", "2"):
            r = r or block(f"--top-module tb_l2 --Mdir work/l2_{sets} -GSETS={sets} src/p6_l2.sv tb/tb_l2.sv", "timeout 100 work/l2_%s/Vtb_l2 +seed={}" % sets, 3)
    if unit == "T":
        r = block("--top-module tb_fpx --Mdir work/fpx src/p6_pkg.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv tb/tb_fpx.sv",
                  "mkdir -p work; gcc -O1 -w -o work/v{0} tb/fp_vectors.c && work/v{0} 100000 > work/fp.txt && timeout 100 work/fpx/Vtb_fpx +seed={0}", 2)
    if unit == "X":
        if sh("JOBS=2 bash scripts/build_core.sh core").returncode:
            r = "DOES NOT BUILD"
        elif sh("JOBS=1 bash tb/test_fp.sh work/core/lockstep 24").returncode:
            r = "caught by test_fp"
    if unit in "CO" and r is None:
        r = core()
    shutil.rmtree(d, ignore_errors=True)
    return f"{i} {name} {what}: {r or 'escaped'}"


jobs = int(sys.argv[1]) if len(sys.argv) > 1 else 2
# The x87 arithmetic of the Pentium, where the copies find it
(P / "work").mkdir(exist_ok=True)
if not (P / "work" / "intel_pentium").exists():
    (P / "work" / "intel_pentium").symlink_to(P.parents[1] / "intel_pentium")
with ThreadPoolExecutor(jobs) as e:
    for r in e.map(one, [int(v) for v in sys.argv[2:]] or range(len(ERRORS))):
        print(r, flush=True)
