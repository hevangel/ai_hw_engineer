// Pentium Pro processor core: front end, out-of-order engine, execution
// units and the memory order buffer with the data cache.
//
// Not there yet: segment limits and loads, exceptions (the core stops and
// reports the vector), x87. The paging controls come with `sys`; the
// instructions that write them do not exist yet.
module p6_core
    import p6_pkg::*;
#(parameter bit BP = 1, parameter int DECODERS = 3, parameter int ROB_N = 40, parameter int RS_N = 20, parameter bit INORDER = 0,
  parameter int MSHR = 4, parameter bit FORWARD = 1) (
    input  logic          clk, rst_n,
    input  sys_t          sys,
    input  logic [31:0]   rst_eip,
    output logic          halted,                // stopped by an exception or HLT
    output logic [31:0]   vector, vector_eip,    // bit 9: HLT, bit 8: instruction not implemented yet
    output logic [31:0]   cr2,                   // of a page fault (vector 14)
    output logic [3:0]    pf_err,                // ... its error code {RSVD, U, W, P}
    // Second-level cache: data
    output logic          rq_v,
    output logic [1:0]    rq_id,
    output logic [35:3]   rq_pa,
    output logic          rq_own,
    input  logic          rq_ready,
    input  logic          rs_v,
    input  logic [1:0]    rs_id, rs_chunk,
    input  logic [63:0]   rs_d,
    input  logic          rs_shared,
    output logic          ev_v,
    output logic [35:5]   ev_pa,
    output logic [255:0]  ev_d,
    input  logic          ev_ready,
    input  logic          sn_v, sn_inv,
    input  logic [35:5]   sn_pa,
    output logic          sn_hit, sn_hitm,
    output logic [255:0]  sn_d,
    // ... and instructions
    output logic          irq_v,
    output logic [35:3]   irq_pa,
    input  logic          irq_ready,
    input  logic          irs_v,
    input  logic [1:0]    irs_chunk,
    input  logic [63:0]   irs_d
);
    // Restart of the front end
    logic go, dgo, boot; logic [31:0] go_la, dgo_la; rsp_t go_rsp, dgo_rsp;
    logic nuke, refetch, restart, clear, fault, flush;
    logic go_df, df;                             // direction flag of the retired instructions

    // Translation and the walker's way into the data cache
    logic it_hit, it_fault; logic [35:12] it_pa;
    logic [1:0] t_hit, t_fault, t_old; logic [1:0][35:12] t_pa; logic t_wake;
    logic w_v, w_hi, w_ack; logic [35:3] w_pa; logic [6:5] w_set; logic [31:0] w_exp; logic [63:0] w_d;
    logic [31:0] i_cr2, d_cr2; logic [3:0] i_err, d_err;
    logic empty, front_empty, fetch_empty, sb_empty;

    logic bp_req, bp_use, bp_hit; logic [31:0] bp_la, bp_tgt; logic [3:0] bp_off; logic [15:0] bp_known;
    rsp_t bp_rsp, bp_rsp_b;
    logic jv; uop_t ju; logic [31:0] jtgt; wb_t [2:0] wb;
    /* verilator lint_off PINCONNECTEMPTY */
    p6_bpu u_bpu (.clk, .rst_n, .req(bp_req), .req_la(bp_la), .hit(bp_hit), .hit_off(bp_off), .hit_tgt(bp_tgt), .known(bp_known), .rsp(bp_rsp), .rsp_b(bp_rsp_b),
        .use_v(bp_use), .up_v(jv), .up_la(sys.base[1] + ju.next - 32'd1),
        .up_tgt(sys.base[1] + (ju.op == X_JIND ? jtgt : ju.imm)), .up_type(ju.bt), .up_taken(wb[1].taken),
        .restart(go || dgo), .restart_rsp(go ? go_rsp : dgo_rsp));

    logic it_v; logic [31:0] it_la; logic ic_v, ic_hit; logic [35:4] ic_pa; logic [127:0] ic_d;
    insn_t [2:0] x; logic [1:0] x_n, x_room;
    p6_fetch #(.BP(BP)) u_fetch (.clk, .rst_n, .d32(sys.cs32), .go(go || dgo), .go_la(go ? go_la : dgo_la), .stop(fault || halted),
        .bp_req, .bp_use, .bp_la, .bp_hit, .bp_off, .bp_tgt, .bp_known, .bp_rsp, .bp_rsp_b,
        .t_v(it_v), .t_la(it_la), .t_hit(it_hit), .t_fault(it_fault), .t_pa(it_pa), .ic_v, .ic_pa, .ic_hit, .ic_d, .x, .x_n, .x_room, .empty(fetch_empty));
    p6_icache u_icache (.clk, .rst_n, .v(ic_v), .pa(ic_pa), .hit(ic_hit), .d(ic_d), .rq_v(irq_v), .rq_pa(irq_pa), .rq_ready(irq_ready),
        .rs_v(irs_v), .rs_chunk(irs_chunk), .rs_d(irs_d), .inv(sn_v && sn_inv), .inv_pa(sn_pa));

    uop_t [2:0] q; logic [1:0] q_n, q_pop;
    p6_front #(.DECODERS(DECODERS)) u_front (.clk, .rst_n, .sys, .x, .x_n, .x_room, .go(go || fault || halted), .go_df, .dgo, .dgo_la, .dgo_rsp,
        .q, .q_n, .q_pop, .empty(front_empty));

    // Engine
    logic [4:0] ready, lb_room, sb_room; iss_t [4:0] iss; tag_t tail, head, restart_tag, nuke_tag;
    logic [1:0] fin_v, fin_fault; tag_t [1:0] fin_tag;
    logic [2:0] rt_v; tag_t [2:0] rt_tag; uop_t [2:0] rt_u;
    p6_ooo #(.ROB_N(ROB_N), .RS_N(RS_N), .INORDER(INORDER)) u_ooo (.clk, .rst_n, .q, .q_n, .q_pop, .lb_room, .sb_room, .tail, .ready, .iss, .wb,
        .fin_v, .fin_tag, .fin_fault, .hold(1'b0), .rt_v, .rt_tag, .rt_u, .nuke, .nuke_tag, .refetch, .boundary(), .restart, .clear, .fault, .flush, .restart_tag, .head, .empty);
    p6_port0 #(.ROB_N(ROB_N)) u_p0 (.clk, .rst_n, .ready(ready[0]), .iss(iss[0]), .wb(wb[0]), .head, .restart, .clear, .restart_tag);
    p6_port1 u_p1 (.clk, .rst_n, .ready(ready[1]), .iss(iss[1]), .wb(wb[1]), .target(jtgt), .br(jv), .bu(ju));

    // Address units: two registers, a scale, an offset and the segment base
    iss_t e2, e3, e4;
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [31:0] agu(input iss_t i);
    /* verilator lint_on UNUSEDSIGNAL */
        logic [31:0] ea;
        ea = i.a[31:0] + (i.b[31:0] << i.u.sc) + i.u.imm;
        if (i.u.a16) ea[31:16] = 0;
        return sys.base[i.u.seg] + ea;
    endfunction
    always_ff @(posedge clk) begin
        e2 <= iss[2]; e3 <= iss[3]; e4 <= iss[4];
        if (!rst_n) begin e2.v <= 0; e3.v <= 0; e4.v <= 0; end
    end
    logic [1:0] t_v; logic [1:0][31:0] t_la;
    assign ready[4] = 1;
    p6_mob #(.ROB_N(ROB_N), .MSHR(MSHR), .FORWARD(FORWARD)) u_mob (.clk, .rst_n, .al_u(q), .al_n(q_pop), .tail, .lb_room, .sb_room,
        .ld_ready(ready[2]), .sta_ready(ready[3]), .ld_v(e2.v), .ld_tag(e2.tag), .ld_la(agu(e2)), .sta_v(e3.v), .sta_tag(e3.tag), .sta_la(agu(e3)),
        .std_v(e4.v), .std_tag(e4.tag), .std_d(e4.b[63:0]), .t_v, .t_la, .t_hit, .t_fault,
        .t_pa, .t_wake, .t_old, .w_v, .w_pa, .w_hi, .w_set, .w_exp, .w_ack, .w_d, .ld_wb(wb[2]), .sta_fin(fin_v[0]), .std_fin(fin_v[1]), .sta_fault(fin_fault[0]),
        .sta_ftag(fin_tag[0]), .std_ftag(fin_tag[1]), .rt_v, .rt_tag, .head, .restart, .clear, .restart_tag, .nuke, .nuke_tag, .sb_empty,
        .rq_v, .rq_id, .rq_pa, .rq_own, .rq_ready, .rs_v, .rs_id, .rs_chunk, .rs_d, .rs_shared, .ev_v, .ev_pa, .ev_d, .ev_ready,
        .sn_v, .sn_inv, .sn_pa, .sn_hit, .sn_hitm, .sn_d);
    /* verilator lint_on PINCONNECTEMPTY */
    assign fin_fault[1] = 0;

    // Instruction fetch is the oldest when nothing is left in the machine
    p6_mmu u_mmu (.clk, .rst_n, .sys, .flush(1'b0), .flush_all(1'b0), .inv(1'b0), .inv_la(32'b0), .drop(clear || go || dgo),
        .i_v(it_v), .i_la(it_la), .i_old(empty && front_empty && fetch_empty && sb_empty), .i_hit(it_hit), .i_fault(it_fault), .i_pa(it_pa),
        .d_v(t_v), .d_la(t_la), .d_old(t_old), .d_hit(t_hit), .d_fault(t_fault), .d_pa(t_pa), .wake(t_wake),
        .i_cr2, .d_cr2, .i_err, .d_err, .w_v, .w_pa, .w_hi, .w_set, .w_exp, .w_ack, .w_d);

    // Where fetching goes on: after a misprediction as soon as the branch has
    // executed, else when the oldest instruction has to be repeated
    always_comb begin
        go = boot || refetch || restart;
        go_la = sys.base[1] + (boot ? rst_eip : refetch ? rt_u[0].eip : jtgt);
        go_rsp = boot ? '0 : refetch ? rt_u[0].rsp : ju.rsp;
        go_df = restart && !refetch ? ju.df : df;
    end
    always_ff @(posedge clk) begin
        boot <= 0;
        for (int i = 0; i < 3; i++) if (rt_v[i]) df <= rt_u[i].df;
        if (fault) begin
            halted <= 1; vector_eip <= rt_u[0].eip;
            vector <= rt_u[0].port == P_NONE ? rt_u[0].imm : rt_u[0].port == P_0 ? 32'd0 : 32'd14;
            cr2 <= rt_u[0].port == P_NONE ? i_cr2 : d_cr2; pf_err <= rt_u[0].port == P_NONE ? i_err : d_err;
        end
        if (!rst_n) begin boot <= 1; halted <= 0; df <= 0; vector <= 0; vector_eip <= 0; cr2 <= 0; pf_err <= 0; end
    end
    logic unused;
    assign unused = &{1'b0, flush, ju, e4.u, e4.a, e2.f, e3.f, e4.f};
endmodule
