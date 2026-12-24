// Reservation station: one pool of 20 micro-ops for five ports. A micro-op
// leaves as soon as its operands are present or on a result bus in this
// clock, so dependent one-clock operations run in consecutive clocks. Each
// port takes its oldest ready micro-op.
module p6_rs
    import p6_pkg::*;
#(parameter int RS_N = 20, parameter int ROB_N = 40, parameter bit INORDER = 0) (
    input  logic          clk, rst_n,
    input  logic [2:0]    in_v,
    input  iss_t [2:0]    in,
    input  logic [2:0]    in_ar, in_br, in_fr,
    input  tag_t [2:0]    in_at, in_bt, in_ft,
    input  logic [2:0]    in_ash, in_bsh,
    output logic          take,                  // the whole group fits
    input  wb_t [2:0]     wb,
    input  tag_t          head,
    input  logic          restart,
    input  tag_t          restart_tag,
    input  logic          clear,
    input  logic [4:0]    ready,                 // port accepts a micro-op
    output iss_t [4:0]    iss
);
    typedef struct packed {
        iss_t i;
        logic ar, br, fr;
        tag_t at, bt, ft;
        logic ash, bsh;
    } ent_t;
    ent_t rs [RS_N];
    ent_t rn [RS_N];

    function automatic logic [6:0] age(input tag_t t);
        return t >= head ? {1'b0, t} - {1'b0, head} : {1'b0, t} + 7'(ROB_N) - {1'b0, head};
    endfunction

    // Wake up from the result buses, then select
    logic [RS_N-1:0] gone, rdy;
    always_comb begin
        logic [6:0] best;
        for (int e = 0; e < RS_N; e++) begin
            rn[e] = rs[e];
            for (int k = 0; k < 3; k++) if (wb[k].v) begin
                if (!rs[e].ar && rs[e].at == wb[k].tag) begin rn[e].ar = 1; rn[e].i.a = opart(wb[k].d, rs[e].ash, rs[e].i.u.a); end
                if (!rs[e].br && rs[e].bt == wb[k].tag) begin rn[e].br = 1; rn[e].i.b = opart(wb[k].d, rs[e].bsh, rs[e].i.u.b); end
                if (!rs[e].fr && rs[e].ft == wb[k].tag) begin rn[e].fr = 1; rn[e].i.f = wb[k].f; end
            end
            if (clear || (restart && age(rs[e].i.tag) > age(restart_tag))) rn[e].i.v = 0;
            rdy[e] = rn[e].i.v && rn[e].ar && rn[e].br && rn[e].fr;
        end
        // For comparison: only the oldest micro-op may leave
        if (INORDER) for (int e = 0; e < RS_N; e++) for (int o = 0; o < RS_N; o++)
            if (rn[o].i.v && age(rn[o].i.tag) < age(rn[e].i.tag)) rdy[e] = 0;
        gone = 0; iss = '0;
        for (int p = 0; p < 5; p++) begin
            best = 7'h7f;
            for (int e = 0; e < RS_N; e++) if (rdy[e] && ready[p] && rn[e].i.u.port == port_t'(p) && age(rn[e].i.tag) < best) begin
                best = age(rn[e].i.tag); iss[p] = rn[e].i;
            end
            for (int e = 0; e < RS_N; e++) if (rdy[e] && best != 7'h7f && rn[e].i.tag == iss[p].tag) gone[e] = 1;
        end
    end

    // Allocation: general ALU micro-ops go to the port with less work
    logic [5:0] n0, n1, free;
    logic [2:0] want;
    logic [2:0][4:0] slot;
    port_t [2:0] pt;
    always_comb begin
        logic [RS_N-1:0] used;
        logic [5:0] m0, m1;
        n0 = 0; n1 = 0; free = 0; used = 0;
        for (int e = 0; e < RS_N; e++) begin
            used[e] = rs[e].i.v;
            if (!rs[e].i.v) free = free + 1;
            else if (!gone[e]) begin n0 = n0 + 6'(rs[e].i.u.port == P_0); n1 = n1 + 6'(rs[e].i.u.port == P_1); end
        end
        m0 = n0; m1 = n1; slot = '0; want = 0; pt = '{default: P_NONE};
        for (int i = 0; i < 3; i++) begin
            want[i] = in_v[i] && in[i].u.port != P_NONE;
            pt[i] = in[i].u.port;
            if (pt[i] == P_01) pt[i] = m0 <= m1 ? P_0 : P_1;
            if (want[i]) begin
                m0 = m0 + 6'(pt[i] == P_0); m1 = m1 + 6'(pt[i] == P_1);
                for (int e = RS_N - 1; e >= 0; e--) if (!used[e]) slot[i] = 5'(e);
                used[slot[i]] = 1;
            end
        end
        take = free >= 6'(want[0]) + 6'(want[1]) + 6'(want[2]);
    end

    always_ff @(posedge clk) begin
        for (int e = 0; e < RS_N; e++) begin
            rs[e] <= rn[e];
            if (gone[e]) rs[e].i.v <= 0;
        end
        // Only a group that is still wanted enters
        for (int i = 0; i < 3; i++) if (take && want[i] && !restart && !clear) begin
            rs[slot[i]].i <= in[i]; rs[slot[i]].i.v <= 1; rs[slot[i]].i.u.port <= pt[i];
            rs[slot[i]].ar <= in_ar[i]; rs[slot[i]].br <= in_br[i]; rs[slot[i]].fr <= in_fr[i];
            rs[slot[i]].at <= in_at[i]; rs[slot[i]].bt <= in_bt[i]; rs[slot[i]].ft <= in_ft[i];
            rs[slot[i]].ash <= in_ash[i]; rs[slot[i]].bsh <= in_bsh[i];
        end
        if (!rst_n) for (int e = 0; e < RS_N; e++) rs[e].i.v <= 0;
    end
endmodule
