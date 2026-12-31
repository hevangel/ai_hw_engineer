// Out-of-order engine without its execution units: alias table, reorder
// buffer and reservation station.
module p6_ooo
    import p6_pkg::*;
#(parameter int ROB_N = 40, parameter int RS_N = 20, parameter bit INORDER = 0, parameter bit POWER_ON = 0) (
    input  logic          clk, rst_n, warm,
    input  logic [ROB_N-1:0] code_store,        // store data tags that may modify fetched code
    input  uop_t [2:0]    q,
    input  logic [1:0]    q_n,
    output logic          resource_stall, partial_stall,
    output logic [1:0]    q_pop,
    input  logic [4:0]    lb_room, sb_room,
    output tag_t          tail,
    input  logic [4:0]    ready,
    output iss_t [4:0]    iss,
    input  wb_t [2:0]     wb,
    input  logic [1:0]    fin_v,
    input  tag_t [1:0]    fin_tag,
    input  logic [1:0]    fin_fault,
    input  logic          hold,
    input  logic          shadow,
    output logic [31:0]   head_eip, branch_target,
    output logic          branch_taken, branch_miss, taken_miss, rep_exit,
    output logic          at_boundary,
    input  logic          int_take,
    output logic [2:0]    rt_v,
    output tag_t [2:0]    rt_tag,
    output uop_t [2:0]    rt_u,
    input  logic          nuke,
    input  tag_t          nuke_tag,
    output logic          refetch,
    output logic          boundary, restart, clear, fault, flush,
    output tag_t          restart_tag, head,
    output logic          empty,                 // nothing between renaming and retirement
    input  logic          sy_we,
    input  logic          sy_w16,
    input  lreg_t         sy_r,
    input  logic [31:0]   sy_d,
    input  logic          sy_fwe,
    input  logic [5:0]    sy_f,
    output logic [31:0]   sy_eax, sy_ecx, sy_edx, sy_esi, sy_edi, sy_ebx, sy_ebp,
    output logic [31:0]   sy_esp, sy_t0, sy_t1,
    output logic [5:0]    sy_af,
    input  logic          fp_ne, ignne_n,
    input  logic [5:0]    fp_mask,
    output logic          fp_abort,
    input  logic          fsw_clex,
    input  logic          fsw_init,
    input  logic [2:0]    sy_fsel,
    input  logic          sy_fpwe,
    input  logic [79:0]   sy_fpd,
    output logic [79:0]   sy_frd,
    input  logic          fsw_we,
    input  logic [10:0]   fsw_d,
    output logic [10:0]   fsw
);
    logic [6:0] room;
    logic [2:0] s_v, s_ain, s_bin, s_fin, s_ash, s_bsh, s_ar, s_br, s_fr;
    uop_t [2:0] s_u;
    tag_t [2:0] s_tag, s_at, s_bt, s_ft;
    logic s_ready, take;
    logic [2:0][DW-1:0] s_a, s_b;
    logic [2:0][5:0] s_f;
    iss_t [2:0] in;

    p6_rat #(.ROB_N(ROB_N)) u_rat (.*, .s_take(take));
    p6_rob #(.ROB_N(ROB_N), .POWER_ON(POWER_ON)) u_rob (.*, .al_n(q_pop));
    assign empty = room == 7'(ROB_N) && s_v == 0;
    always_comb for (int i = 0; i < 3; i++) begin
        in[i].v = s_v[i]; in[i].tag = s_tag[i]; in[i].u = s_u[i];
        in[i].a = s_u[i].a.v ? s_a[i] : '0; in[i].b = s_u[i].b.v || s_u[i].bimm ? s_b[i] : '0; in[i].f = s_f[i];
    end
    p6_rs #(.RS_N(RS_N), .ROB_N(ROB_N), .INORDER(INORDER)) u_rs (.*, .in_v(s_v & {3{s_ready}}), .in_ar(s_ar), .in_br(s_br), .in_fr(s_fr),
        .in_at(s_at), .in_bt(s_bt), .in_ft(s_ft), .in_ash(s_ash), .in_bsh(s_bsh));
`ifdef FORMAL_ENGINE
    `include "p6_ooo_seq.svh"
`endif
endmodule
