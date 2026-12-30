// In-order front end behind the length decoder: instruction buffer, the
// three decoders with the 4-1-1 rule, the microcode sequencer, the static
// branch rules and the queue of six micro-ops (OPT 2.2, FOG 6.3).
module p6_front
    import p6_pkg::*, p6_ucode_pkg::*;
#(parameter int DECODERS = 3) (
    input  logic          clk, rst_n,
    input  sys_t          sys,
    // Instructions
    input  insn_t [2:0]   x,
    input  logic [1:0]    x_n,
    output decode_events_t decoded,
    output logic [1:0]    x_room,
    // Restart by the core
    input  logic          go,
    input  logic          go_df,
    input  fps_t          go_fps,
    // Restart by a decoder: a branch that the predictor did not know, in stage RAT (OPT fig. 2-4)
    output logic          dgo,
    output logic [31:0]   dgo_la,
    output rsp_t          dgo_rsp,               // ... with the return stack after it
    // Micro-ops
    output uop_t [2:0]    q,
    output logic [1:0]    q_n,
    input  logic [1:0]    q_pop,
    output logic          empty                  // no instruction and no micro-op here
);
    localparam int IQ = 6, UQ = 6;
    insn_t iq [IQ], iqn [IQ]; logic [2:0] in_, inn;
    uop_t  uq [UQ], uqn [UQ]; logic [2:0] un, unn;
    logic  df;
    fps_t  fps, fps0;                            // x87 stack; after the instruction of D0

    // Decoders. D0 is the microcode sequencer too: an instruction of more than
    // one line stays in place 0 until its last line has gone out
    uop_t [3:0] u0; uop_t [0:0] u1, u2;
    logic [2:1] one; logic [2:0] br, dir; btype_t [2:0] bt; logic [2:0][31:0] tl; logic [2:0] tl_ok; logic [2:0] n0; logic more, pass; line_t next;
    logic ms_v; line_t ms_l; logic [5:0] ms_it;
    // CLD and STD act here: the flag as each decoder sees it, and after them
    logic [3:0] dfs;
    assign dfs[0] = df;
    for (genvar g = 0; g < 3; g++) begin : g_df
        assign dfs[g+1] = !iq[g].tb && !iq[g].pf && iq[g].op[7:1] == 7'h7e ? iq[g].op[0] : dfs[g];
    end
    /* verilator lint_off PINCONNECTEMPTY */
    p6_decode #(.N(4)) d0 (.x(iq[0]), .sys, .df(dfs[0]), .df_n(dfs[1]), .fps, .fps_n(fps0), .go_on(ms_v), .line(ms_l), .it(ms_it), .u(u0), .one(), .n(n0), .more, .pass, .next,
        .br(br[0]), .direct(dir[0]), .bt(bt[0]), .tl(tl[0]), .tl_ok(tl_ok[0]));
    // Only string instructions and PUSHF look at the flag before them
    p6_decode #(.N(1)) d1 (.x(iq[1]), .sys, .df(1'b0), .df_n(dfs[2]), .fps(fps0), .fps_n(), .go_on(1'b0), .line(L_FAULT), .it(6'd0), .u(u1), .one(one[1]), .n(), .more(), .pass(), .next(),
        .br(br[1]), .direct(dir[1]), .bt(bt[1]), .tl(tl[1]), .tl_ok(tl_ok[1]));
    p6_decode #(.N(1)) d2 (.x(iq[2]), .sys, .df(1'b0), .df_n(dfs[3]), .fps(fps0), .fps_n(), .go_on(1'b0), .line(L_FAULT), .it(6'd0), .u(u2), .one(one[2]), .n(), .more(), .pass(), .next(),
        .br(br[2]), .direct(dir[2]), .bt(bt[2]), .tl(tl[2]), .tl_ok(tl_ok[2]));
    /* verilator lint_on PINCONNECTEMPTY */

    // Branch direction and the return stack position after the instruction
    logic [2:0] taken, redir; logic [2:0][31:0] rla; rsp_t [2:0] rsp;
    always_comb for (int i = 0; i < 3; i++) begin
        taken[i] = 0; redir[i] = 0; rla[i] = iq[i].nla; rsp[i] = iq[i].rsp;
        if (br[i]) begin
            // Static rule (OPT 2.2.3.1): backward taken, forward not taken, by the sign of the distance
            taken[i] = iq[i].hit || (dir[i] && !iq[i].known && (bt[i] != BT_COND || iq[i].imm[31]));
            if (dir[i] && taken[i] && !(iq[i].hit && tl_ok[i])) begin redir[i] = 1; rla[i] = tl[i]; end
            if (!iq[i].hit && bt[i] == BT_CALL) begin
                // Restarting the fetch unit is also what puts the address on the stack
                rsp[i] = '{v: 1'b1, sp: iq[i].rsp.sp + 4'd1, top: iq[i].nla}; redir[i] = 1;
            end
            if (!iq[i].hit && bt[i] == BT_RET) rsp[i] = '{v: 1'b0, sp: iq[i].rsp.sp - 4'd1, top: '0};
        end else redir[i] = iq[i].hit;           // the predictor took something else for a jump
    end

    // What goes out: a whole line of D0, then one micro-op each of D1 and D2
    logic [2:0] ok;                              // the decoder delivers
    logic [1:0] eat; logic hold;                 // instructions that leave; the first one stays for its next line
    uop_t [5:0] out; logic [2:0] on;
    logic [2:0] left, free, stay;
    logic rd; logic [31:0] rd_la; rsp_t rd_rsp;  // restart, found in this clock
    always_comb begin
        left = un - 3'(q_pop);
        free = 3'(UQ) - left;
        ok[0] = in_ != 0 && free >= n0;
        // One micro-op and at most seven bytes for D1 and D2 (OPT 2.2). They wait for a sequence
        ok[1] = ok[0] && !more && !ms_v && !redir[0] && DECODERS > 1 && in_ > 1 && one[1] && iq[1].len <= 7 && free > n0;
        ok[2] = ok[1] && !redir[1] && DECODERS > 2 && in_ > 2 && one[2] && iq[2].len <= 7 && free > n0 + 3'd1;
        hold = ok[0] && more;
        eat = ok[2] ? 2'd3 : ok[1] ? 2'd2 : {1'b0, ok[0] && !more};
        on = ok[0] ? n0 + 3'(ok[1]) + 3'(ok[2]) : 3'd0;
        rd = 1; rd_la = rla[0]; rd_rsp = rsp[0];
        if (ok[0] && redir[0]) ;                 // also with the second line of an indirect call, which does no harm
        else if (ok[1] && redir[1]) begin rd_la = rla[1]; rd_rsp = rsp[1]; end
        else if (ok[2] && redir[2]) begin rd_la = rla[2]; rd_rsp = rsp[2]; end
        else rd = 0;

        for (int i = 0; i < 6; i++) begin
            // Place i holds D0 below n0, then D1, then D2
            if (i < 4 && 3'(i) < n0) begin out[i] = u0[2'(i)]; out[i].ptaken = taken[0]; out[i].rsp = rsp[0]; end
            else if (3'(i) == n0) begin out[i] = u1[0]; out[i].ptaken = taken[1]; out[i].rsp = rsp[1]; end
            else begin out[i] = u2[0]; out[i].ptaken = taken[2]; out[i].rsp = rsp[2]; end
        end
        for (int i = 0; i < UQ; i++) begin
            uqn[i] = uq[i];
            for (int p = 1; p < 4; p++) begin if (q_pop == 2'(p) && i + p < UQ) uqn[i] = uq[i + p]; end
            for (int l = 0; l <= i; l++) if (left == 3'(l)) uqn[i] = out[i - l];
        end
        unn = left + on;
        // Instruction buffer
        stay = in_ - 3'(eat);
        for (int i = 0; i < IQ; i++) begin
            iqn[i] = iq[i];
            for (int p = 1; p < 4; p++) begin if (eat == 2'(p) && i + p < IQ) iqn[i] = iq[i + p]; end
            for (int p = 0; p < 3 && p <= i; p++) if (stay == 3'(i - p)) iqn[i] = x[p];
        end
        // What arrives until the fetch unit has restarted is not wanted
        inn = rd ? {2'b0, hold} : dgo ? stay : stay + 3'(x_n);
        for (int i = 0; i < 3; i++) q[i] = uq[i];
        q_n = un > 3 ? 2'd3 : un[1:0];
    end
    always_comb begin
        decoded = '0;
        for (int i = 0; i < 3; i++) if (!go && ok[i] && !(i == 0 && ms_v)) begin
            decoded.instructions += 1;
            decoded.branches += 2'(br[i]);
            decoded.misses += 2'(br[i] && !iq[i].known);
            decoded.bogus += 2'(!br[i] && iq[i].hit);
        end
    end
    assign empty = in_ == 0 && un == 0 && !dgo;
    // Room for what the length decoder finds in this clock, without the places that become free
    assign x_room = 3'(IQ) - in_ > 3 ? 2'd3 : 2'(3'(IQ) - in_);

    always_ff @(posedge clk) begin
        uq <= uqn; un <= unn; iq <= iqn; in_ <= inn;
        dgo <= rd; dgo_la <= rd_la; dgo_rsp <= rd_rsp;
        df <= dfs[eat];                          // it goes along with every micro-op
        if (ok[0] && !more) fps <= fps0;   // once for an instruction of two lines
        if (ok[0]) begin
            ms_v <= more; ms_l <= next;
            // The level of ENTER needs five bits; a repeated instruction needs none
            ms_it <= !more ? 6'd0 : ms_it + 6'(pass);
        end
        if (go) begin un <= 0; in_ <= 0; ms_v <= 0; ms_it <= 0; dgo <= 0; df <= go_df; fps <= go_fps; end
        if (!rst_n) begin un <= 0; in_ <= 0; ms_v <= 0; ms_it <= 0; dgo <= 0; df <= 0; fps <= FPS_RESET; end
    end
endmodule
