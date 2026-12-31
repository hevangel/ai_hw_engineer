// Decoders with microcode, integer core and special registers: everything in front of fetch and load/store unit
// (specification 7 and 8).
module k7_core
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  sreg_t              init,            // state after reset
    input  logic [REGS-1:0][31:0] init_r,
    // Fetch
    input  logic               flush,
    input  logic               win_v,
    input  win_t               win,
    output logic               win_ready,
    output logic               redo,
    output logic [31:0]        redo_eip,
    output cl_t                redo_cl,
    output logic               redirect,
    output logic [31:0]        redirect_eip,
    output cl_t                kill_cl, ret_cl,
    output logic               trap, ret_end,
    output exc_t               trap_exc,
    output logic [31:0]        trap_eip,
    // What the fetch does not repeat is an exception
    input  logic               exc_v,
    input  exc_t               exc,
    input  pf_t                exc_pf,
    output logic               exact,           // every fault is one: the instruction cannot start again
    // Load/store unit
    input  logic [3:0]         ls_free,
    output lsd_t [2:0]         lsd,
    output lsa_t [2:0]         lsa,
    output lss_t [2:0]         lss,
    input  res_t [1:0]         ldr,
    input  logic [1:0]         ld_miss,
    input  exc_t [1:0]         ld_exc,
    input  logic [1:0]         st_v, st_sync,
    input  tag_t [1:0]         st_tag,
    input  exc_t [1:0]         st_exc,
    input  logic               re_v,
    input  tag_t               re_tag,
    output kill_t              kill,
    output logic [2:0]         safe,
    output logic               old_v,
    output tag_t               old,
    input  logic               ls_quiet,        // no store is in LS1, LS2 or a write buffer
    output logic               drain,           // that is waited for: close the write buffers
    // Modes and translation
    output mode_t              mode,
    output sreg_t              sreg,
    output logic               tlb_flush, tlb_flush_all, tlb_inv,
    output logic [31:12]       tlb_lin,
    input  pdpt_t              pd,              // PDPTEs, read by the page walker
    output logic               pd_v,
    output logic [31:3]        pd_a,
    output logic               shutdown, halted,
    // Lines, for the floating-point unit and the benches
    output logic               v, ready,
    output mop_t [2:0]         line,
    output info_t              info,
    output logic               ret_v,
    output logic [2:0]         ret, ret_st,
    output logic [1:0]         ret_n,
    output logic [31:0]        ret_eip,
    output logic [4:0]         ret_line,
    output logic [REGS-1:0][31:0] arch,
    output flags_t             arch_f
);
    logic        sr_we, seq_v, seq_yes, trap_soft, trap_load;
    sr_t         sr_i, sr_wi;
    logic        vm;
    logic [7:0][31:0] seg_base, seg_limit;
    logic [7:0][15:0] seg_attr;
    logic [31:0] sr_q, sr_d, seq_d;
    // D of the attributes is bit 14, as in a descriptor
    assign mode = '{d32: sreg.attr[1][14], ss32: sreg.attr[2][14], em: sreg.cr0[2], ts: sreg.cr0[3], mp: sreg.cr0[1], pe: sreg.cr0[0],
                    stk32: sreg.stk_attr[14], vm: vm, vme: sreg.cr4[0], pvi: sreg.cr4[1], ac: sreg.cr0[18] && arch[R_EF][18] && sreg.cpl == 2'd3 && sreg.cr0[0],
                    cpl: sreg.cpl, iopl: arch[R_EF][13:12]};
    assign vm   = arch[R_EF][17];
    // For addresses: 6 is the whole space, 7 the stack of an inner level
    always_comb begin
        seg_base  = {sreg.stk_base, 32'd0, sreg.base[5:0]};
        seg_limit = {sreg.stk_limit, 32'hffff_ffff, sreg.limit[5:0]};
        seg_attr  = {sreg.stk_attr, 16'h0093, sreg.attr[5:0]};
    end
    assign redo     = v && ready && info.redo;
    assign redo_eip = info.redo_eip;
    assign redo_cl  = info.redo_cl;
    k7_decode u_dec (.clk, .rst_n, .flush, .mode, .in_v(win_v), .in(win), .in_ready(win_ready), .out_v(v), .out(line), .info, .out_ready(ready),
                     .xc_v(exc_v), .xc(exc), .xc_eip(trap_eip), .slow(trap_soft), .again(trap_load), .ret_end, .seq_v, .seq_yes, .seq_d, .xc_code(exc_pf.code), .exact, .shutdown, .halted);
    k7_int u_int (.clk, .rst_n, .in_v(v), .in(line), .info, .in_ready(ready), .ls_quiet, .drain, .seg_base, .seg_limit, .seg_attr, .pe(mode.pe), .ac(mode.ac), .cpl(mode.cpl), .init(init_r),
                  .sr_i, .sr_q, .sr_we, .sr_wi, .sr_d, .seq_v, .seq_yes, .seq_d, .redirect, .redirect_eip, .trap, .trap_exc, .trap_eip,
                  .trap_soft, .trap_load, .ls_free, .lsd, .lsa, .lss, .ldr, .ld_miss, .ld_exc, .st_v, .st_tag, .st_exc, .st_sync, .re_v, .re_tag, .kill,
                  .kill_cl, .ret_cl, .safe, .old_v, .old, .ret_v, .ret, .ret_st, .ret_end, .ret_n, .ret_eip, .ret_line, .arch, .arch_f);
    k7_sreg u_sreg (.clk, .rst_n, .init, .vm, .ri(sr_i), .rd(sr_q), .we(sr_we), .wi(sr_wi), .wd(sr_d), .xc_v(exc_v), .xc(exc), .xc_pf(exc_pf),
                    .s(sreg), .tlb_flush, .tlb_flush_all, .tlb_inv, .tlb_lin, .pd_v, .pd_a, .pd);
endmodule
