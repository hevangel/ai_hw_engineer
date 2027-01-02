// Scheduler of the floating-point unit: twelve lines of three MacroOps (specification 13.4).
//
// The oldest line is number 0. A line that has become empty closes up, one in each clock. SCHED is the clock in which a MacroOp is
// picked; in the next one (FREG) it may come back: its loaded operand was not there, or has to be normalized.
module k7_fsched
    import k7_pkg::*;
(
    input  logic            clk, rst_n,
    input  kill_t           kill,
    input  logic [1:0]      busy,               // lines on the way to here
    output logic            room,               // for one more behind them
    input  logic            in_v,
    input  fop_t [2:0]      in,
    // Loads: expected in this clock; not there, one clock later
    input  res_t [1:0]      ldr,
    input  logic [1:0]      ld_miss,
    // FMUL: this clock's place belongs to the division. It ends with the multiplication that starts there
    input  logic            take, take_end,
    input  tag_t            take_tag,
    input  logic            take_dv,
    input  preg_t           take_d,
    input  logic            div_busy,           // another division, root or remainder may not start
    // One MacroOp for each pipe
    output fpick_t [2:0]    pick,
    input  logic [2:0]      back, back_den      // the one that was picked a clock ago: pick it again; normalize the operand first
);
`ifdef F_SMALL
    localparam int N = 3;
`else
    localparam int N = 12;
`endif
    typedef struct packed {
        fop_t       o;
        logic       out;                        // picked one clock ago
        logic [1:0] on;                         // by this pipe
        logic       ar, br;                     // the registers are ready
        logic       ld;                         // the loaded operand is not
        logic       got, got_n;                 // it came in the last clock, on this port
        logic       nw;                         // it waits for FSTORE
    } ent_t;
    // Results that come: [0] in this clock. Each is also a claim on the result bus
    typedef struct packed {logic v, own, dv, new_; tag_t tag; preg_t d;} wake_t;
    ent_t  [N-1:0][2:0] q, u;
    wake_t [2:0][4:0]   w, w_n;
    logic  [FREGS-1:0]  ready;
    logic  [3:0]        count, hole;
    logic               div_out;                // a division is in FREG
    logic               gap;
    logic  [2:0]        on_bus;                 // a result comes, and somebody may wait for it

    always_comb for (int p = 0; p < 3; p++) on_bus[p] = w[p][0].v && w[p][0].dv && !killed(w[p][0].tag, kill);
    function automatic logic woken(preg_t r, logic own);
        logic y;
        y = 1'b0;
        for (int p = 0; p < 3; p++) y = y || (on_bus[p] && w[p][0].own == own && w[p][0].d == r);
        return y;
    endfunction

    function automatic logic is_div(logic [7:0] f);
        return f inside {F_DIV, F_SQRT, F_PREM, F_PREM1};
    endfunction

    assign room = count + 4'(busy) < 4'(N);
    always_comb begin
        logic [N-1:0][2:0] can, now, port_;
        logic              done;
        logic [2:0]        l;
        u = q;
        for (int i = 0; i < N; i++) for (int k = 0; k < 3; k++) begin
            logic hit;
            u[i][k].ar = q[i][k].ar || woken(q[i][k].o.a.p, 1'b0);
            u[i][k].br = q[i][k].br || woken(q[i][k].o.b.p, 1'b0);
            hit = 1'b0; port_[i][k] = 1'b0;
            for (int n = 0; n < 2; n++) if (ldr[n].v && ldr[n].tag == q[i][k].o.tag) begin hit = 1'b1; port_[i][k] = 1'(n); end
            hit = hit && q[i][k].ld;
            now[i][k] = hit;
            u[i][k].got = hit; u[i][k].got_n = port_[i][k];
            if (q[i][k].got && !ld_miss[q[i][k].got_n]) u[i][k].ld = 1'b0;
            if (q[i][k].ld && woken(q[i][k].o.d, 1'b1)) u[i][k].ld = 1'b0;
            // What was picked is gone, or comes back
            u[i][k].out = 1'b0;
            if (q[i][k].out) begin
                if (!back[q[i][k].on]) u[i][k].o.v = 1'b0;
                else if (back_den[q[i][k].on]) begin u[i][k].nw = 1'b1; u[i][k].ld = 1'b1; end
            end
            if (killed(q[i][k].o.tag, kill)) u[i][k].o.v = 1'b0;
            can[i][k] = q[i][k].o.v && !q[i][k].out && !killed(q[i][k].o.tag, kill) && u[i][k].ar && u[i][k].br &&
                        (!u[i][k].ld || hit) && !(q[i][k].got && ld_miss[q[i][k].got_n]) && !q[i][k].nw;
        end
        for (int p = 0; p < 3; p++) begin
            for (int j = 0; j < 4; j++) begin
                w_n[p][j] = w[p][j + 1];
                w_n[p][j].new_ = 1'b0;
                if ((w[p][j + 1].new_ && back[p]) || killed(w[p][j + 1].tag, kill)) w_n[p][j].v = 1'b0;
            end
            w_n[p][4] = '0;
        end
        // ---- Choice ----
        pick = '0;
        for (int p = 0; p < 3; p++) begin
            done = p == 1 && take;
            for (int i = 0; i < N; i++) for (int k = 0; k < 3; k++) if (!done) begin
                l = flat(q[i][k].o.fop, q[i][k].o.pop);
                if (p == 2 && q[i][k].o.v && q[i][k].nw && !killed(q[i][k].o.tag, kill) && !w[2][4].v) begin
                    done = 1'b1;
                    pick[2] = '{v: 1'b1, own: 1'b1, now: 1'b0, port_: 1'b0, o: q[i][k].o};
                    pick[2].o.fop = F_NORM; pick[2].o.dv = 1'b1;
                    {pick[2].o.ma, pick[2].o.mb} = 2'b01;
                    u[i][k].nw = 1'b0;
                    w_n[2][3] = '{v: 1'b1, own: 1'b1, dv: 1'b1, new_: 1'b0, tag: q[i][k].o.tag, d: q[i][k].o.d};
                end else if (can[i][k] && q[i][k].o.pipe[p] && !u[i][k].out && !(l != 3'd0 && w[p][l].v) &&
                             !(is_div(q[i][k].o.fop) && (div_busy || div_out))) begin
                    done = 1'b1;
                    pick[p] = '{v: 1'b1, own: 1'b0, now: now[i][k], port_: port_[i][k], o: q[i][k].o};
                    u[i][k].out = 1'b1; u[i][k].on = 2'(p);
                    if (l != 3'd0) w_n[p][l - 3'd1] = '{v: 1'b1, own: 1'b0, dv: q[i][k].o.dv, new_: 1'b1, tag: q[i][k].o.tag, d: q[i][k].o.d};
                end
            end
        end
        if (take && take_end) w_n[1][3] = '{v: 1'b1, own: 1'b0, dv: take_dv, new_: 1'b0, tag: take_tag, d: take_d};
        // ---- The first empty line ----
        gap = 1'b0; hole = count;
        for (int i = N - 1; i >= 0; i--)
            if (4'(i) < count && !q[i][0].o.v && !q[i][1].o.v && !q[i][2].o.v) begin gap = 1'b1; hole = 4'(i); end
    end

    ent_t [2:0] e;
    always_comb
        for (int k = 0; k < 3; k++) begin
            e[k] = '0;
            e[k].o = in[k];
            e[k].o.v = in_v && in[k].v && !killed(in[k].tag, kill);
            e[k].ar = !in[k].av || in[k].a.ind || ready[in[k].a.p] || woken(in[k].a.p, 1'b0);
            e[k].br = !in[k].bv || in[k].b.ind || ready[in[k].b.p] || woken(in[k].b.p, 1'b0);
            for (int j = 0; j < k; j++) if (in[j].v && in[j].dv) begin
                if (in[k].av && !in[k].a.ind && in[k].a.p == in[j].d) e[k].ar = 1'b0;
                if (in[k].bv && !in[k].b.ind && in[k].b.p == in[j].d) e[k].br = 1'b0;
            end
            e[k].ld = in[k].ma || in[k].mb;
        end
    always_ff @(posedge clk) begin
        for (int i = 0; i < N; i++) q[i] <= gap && 4'(i) >= hole ? (i < N - 1 ? u[i + 1] : '0) : u[i];
        if (in_v) q[count - 4'(gap)] <= e;
        count <= count - 4'(gap) + 4'(in_v);
        w <= w_n;
        div_out <= pick[1].v && is_div(pick[1].o.fop);
        for (int p = 0; p < 3; p++) if (on_bus[p] && !w[p][0].own) ready[w[p][0].d] <= 1'b1;
        if (in_v) for (int k = 0; k < 3; k++) if (in[k].v && in[k].dv) ready[in[k].d] <= 1'b0;
        if (!rst_n) begin
            q <= '0; count <= '0; w <= '0; ready <= '1; div_out <= 1'b0;
        end
    end
endmodule
