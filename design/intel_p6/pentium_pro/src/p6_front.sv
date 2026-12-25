// In-order front end behind the length decoder: instruction buffer, the
// three decoders with the 4-1-1 rule, the microcode sequencer, the static
// branch rules and the queue of six micro-ops (OPT 2.2, FOG 6.3).
module p6_front
    import p6_pkg::*;
#(parameter int DECODERS = 3) (
    input  logic          clk, rst_n,
    input  sys_t          sys,
    // Instructions
    input  insn_t [2:0]   x,
    input  logic [1:0]    x_n,
    output logic [1:0]    x_room,
    // Restart by the core
    input  logic          go,
    input  logic          go_df,
    // Restart by a decoder: a branch that the predictor did not know
    output logic          dgo,
    output logic [31:0]   dgo_la,
    output logic [1:0]    dgo_rsp,
    output logic          push,                  // a call for the return stack
    output logic [31:0]   push_la,
    output logic [1:0]    push_ix,
    // Micro-ops
    output uop_t [2:0]    q,
    output logic [1:0]    q_n,
    input  logic [1:0]    q_pop
);
    localparam int IQ = 6, UQ = 6;
    insn_t iq [IQ], iqn [IQ]; logic [2:0] in_, inn;
    uop_t  uq [UQ], uqn [UQ]; logic [2:0] un, unn;
    logic  df;

    // Decoders
    uop_t [3:0] u0; uop_t [0:0] u1, u2;
    logic [2:0][4:0] n; logic [2:0] more, br, dir; btype_t [2:0] bt; logic [2:0][31:0] tgt;
    // CLD and STD act here: the flag as each decoder sees it, and after them
    logic [3:0] dfs;
    assign dfs[0] = df;
    for (genvar g = 0; g < 3; g++) begin : g_df
        assign dfs[g+1] = !iq[g].tb && !iq[g].pf && iq[g].op[7:1] == 7'h7e ? iq[g].op[0] : dfs[g];
    end
    p6_flow #(.N(4)) d0 (.x(iq[0]), .it(6'd0), .skip(5'd0), .sys, .df(dfs[0]), .u(u0), .n(n[0]), .more(more[0]), .br(br[0]), .direct(dir[0]), .bt(bt[0]), .tgt(tgt[0]));
    p6_flow #(.N(1)) d1 (.x(iq[1]), .it(6'd0), .skip(5'd0), .sys, .df(dfs[1]), .u(u1), .n(n[1]), .more(more[1]), .br(br[1]), .direct(dir[1]), .bt(bt[1]), .tgt(tgt[1]));
    p6_flow #(.N(1)) d2 (.x(iq[2]), .it(6'd0), .skip(5'd0), .sys, .df(dfs[2]), .u(u2), .n(n[2]), .more(more[2]), .br(br[2]), .direct(dir[2]), .bt(bt[2]), .tgt(tgt[2]));

    // Branch direction and the return stack position after the instruction
    logic [2:0] taken, redir, dpush; logic [2:0][31:0] rla; logic [2:0][1:0] rsp;
    always_comb for (int i = 0; i < 3; i++) begin
        logic [31:0] tl;
        tl = sys.base[1] + tgt[i];
        taken[i] = 0; redir[i] = 0; dpush[i] = 0; rla[i] = iq[i].nla; rsp[i] = iq[i].rsp;
        if (br[i]) begin
            // Static rule (OPT 2.2.3.1): backward taken, forward not taken
            taken[i] = iq[i].hit || (dir[i] && !iq[i].known && (bt[i] != BT_COND || tl <= iq[i].la));
            if (dir[i] && taken[i] && !(iq[i].hit && iq[i].tgt == tl)) begin redir[i] = 1; rla[i] = tl; end
            if (!iq[i].hit && bt[i] == BT_CALL) begin dpush[i] = 1; rsp[i] = iq[i].rsp + 2'd1; end
            if (!iq[i].hit && bt[i] == BT_RET) rsp[i] = iq[i].rsp - 2'd1;
        end else redir[i] = iq[i].hit;           // the predictor took something else for a jump
    end

    // Microcode sequencer
    logic ms_v; insn_t ms_x; logic ms_df, ms_tk; logic [1:0] ms_rsp; logic [5:0] ms_it; logic [4:0] ms_at;
    uop_t [2:0] mu; logic [4:0] mn; logic mmore;
    /* verilator lint_off PINCONNECTEMPTY */
    p6_flow #(.N(3)) ms (.x(ms_x), .it(ms_it), .skip(ms_at), .sys, .df(ms_df), .u(mu), .n(mn), .more(mmore), .br(), .direct(), .bt(), .tgt());
    /* verilator lint_on PINCONNECTEMPTY */

    logic [1:0] eat; logic start; logic [1:0] mt;
    always_comb begin
        logic [2:0] free;
        logic go_on;
        int k;
        dgo = 0; dgo_la = 0; dgo_rsp = 0; push = 0; push_la = 0; push_ix = 0;
        for (int i = 0; i < UQ; i++) uqn[i] = i + 32'(q_pop) < UQ ? uq[3'(i) + 3'(q_pop)] : uq[i];
        k = 32'(un) - 32'(q_pop);
        free = 3'(UQ - k);
        eat = 0; start = 0; mt = 0; go_on = 1;
        if (ms_v) begin
            for (int i = 0; i < 3; i++) if (i < 32'(free) && 5'(i) + ms_at < mn) begin
                uqn[k] = mu[i]; uqn[k].ptaken = ms_tk; uqn[k].rsp = ms_rsp; k = k + 1; mt = 2'(i + 1);
            end
        end else for (int i = 0; i < DECODERS; i++) begin
            // One micro-op and at most seven bytes for D1 and D2 (OPT 2.2)
            if (3'(i) >= in_ || (i != 0 && (more[i] || n[i] != 1 || iq[i].len > 7))) go_on = 0;
            if (i == 0 && go_on && (more[0] || n[0] > 4)) start = 1;
            else if (go_on && 5'(free) < n[i]) go_on = 0;
            if (go_on) begin
                if (!start) begin
                    for (int j = 0; j < 4; j++) if (5'(j) < n[i]) begin
                        uqn[k] = i == 0 ? u0[j] : i == 1 ? u1[0] : u2[0];
                        uqn[k].ptaken = taken[i]; uqn[k].rsp = rsp[i]; k = k + 1;
                    end
                    free = free - n[i][2:0];
                end
                eat = 2'(i + 1);
                if (dpush[i]) begin push = 1; push_la = iq[i].nla; push_ix = rsp[i]; end
                if (redir[i]) begin dgo = 1; dgo_la = rla[i]; dgo_rsp = rsp[i]; end
                if (redir[i] || start || n[i] == 0) go_on = 0;
            end
        end
        unn = 3'(k);
        // Instruction buffer
        for (int i = 0; i < IQ; i++) iqn[i] = i + 32'(eat) < IQ ? iq[3'(i) + 3'(eat)] : iq[i];
        k = 32'(in_) - 32'(eat);
        for (int i = 0; i < 3; i++) if (i < 32'(x_n)) begin iqn[k] = x[i]; k = k + 1; end
        inn = dgo ? 3'd0 : 3'(k);
        for (int i = 0; i < 3; i++) q[i] = uq[i];
        q_n = un > 3 ? 2'd3 : un[1:0];
    end
    // Room for what the length decoder finds in this clock, without the places that become free
    assign x_room = 3'(IQ) - in_ > 3 ? 2'd3 : 2'(3'(IQ) - in_);

    always_ff @(posedge clk) begin
        uq <= uqn; un <= unn; iq <= iqn; in_ <= inn;
        if (!ms_v) df <= dfs[eat];               // it goes along with every micro-op
        if (start) begin
            ms_v <= 1; ms_x <= iq[0]; ms_df <= df; ms_it <= 0; ms_at <= 0; ms_tk <= taken[0]; ms_rsp <= rsp[0];
        end else if (ms_v) begin
            ms_at <= ms_at + 5'(mt);
            if (ms_at + 5'(mt) == mn) begin
                ms_at <= 0;
                // A repeated string instruction goes on until its exit branch is taken
                if (mmore) ms_it <= &ms_it ? ms_it : ms_it + 6'd1; else ms_v <= 0;
            end
        end
        if (go) begin un <= 0; in_ <= 0; ms_v <= 0; df <= go_df; end
        if (!rst_n) begin un <= 0; in_ <= 0; ms_v <= 0; df <= 0; end
    end
endmodule
