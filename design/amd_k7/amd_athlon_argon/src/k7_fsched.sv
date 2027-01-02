// Scheduler of the floating-point unit: twelve lines of three MacroOps (specification 13.4).
//
// The oldest line is number 0. A line that has become empty closes up, one in each clock. SCHED is the clock in which a MacroOp is
// picked; in the next one (FREG) it may come back: its loaded operand was not there, or has to be normalized.
module k7_fsched
    import k7_pkg::*;
(
    input  logic            clk, rst_n,
`ifdef FORMAL
    input  preg_t           f_any,              // free: a register
`endif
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
                l = fclocks(q[i][k].o.fop, q[i][k].o.pop);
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

`ifdef FORMAL
    // All places of the queue, any register. What is assumed is the contract of ICU and renaming
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    preg_t f_r;
    logic  f_done, f_now;                       // the value of f_r exists; or comes now
    assign f_now = f_done || woken(f_r, 1'b0);
    always_ff @(posedge clk) begin
        f_done <= f_now;
        if (in_v) for (int k = 0; k < 3; k++) if (in[k].v && in[k].dv && in[k].d == f_r) f_done <= 1'b0;
        if (!rst_n) begin f_done <= 1'b1; f_r <= f_any; end
    end
    always_comb begin
        if (past) assume (f_r < 7'(FREGS));
        if (take && take_end) assume (!killed(take_tag, kill));
        if (in_v) assume (count - 4'(gap) < 4'(N));         // `room` and `busy`
        for (int k = 0; k < 3; k++) if (in_v) begin
            assume (in[k].tag.place == 2'(k) && in[k].tag.line == in[0].tag.line && in[k].d < 7'(FREGS));
            for (int j = 0; j < k; j++) assume (in[k].d != in[j].d);
            // A place of the ICU is used again only after its MacroOp; its register after all that read it
            for (int i = 0; i < N; i++) for (int j = 0; j < 3; j++) begin
                if (q[i][j].o.v) assume (q[i][j].o.tag != in[k].tag);
                if (q[i][j].o.v && in[k].dv && in[k].d == f_r) assume (!(q[i][j].o.av && q[i][j].o.a.p == f_r) && !(q[i][j].o.bv && q[i][j].o.b.p == f_r));
            end
            if (in[k].v && in[k].dv && in[k].d == f_r) for (int j = 0; j <= k; j++) assume (!(in[j].av && in[j].a.p == f_r) && !(in[j].bv && in[j].b.p == f_r));
        end
    end
`ifdef F_BUS
    // In one clock from any state: what was removed keeps no result bus. That it is not picked is shown below
    always_comb for (int p = 0; p < 3; p++) for (int j = 0; j < 4; j++) if (w_n[p][j].v && !w_n[p][j].own && !pick[p].v) assert (!killed(w_n[p][j].tag, kill));
`else
    always_comb if (past) begin
        assert (count <= 4'(N));
        assert (!ready[f_r] || f_done);
        for (int p = 0; p < 3; p++) assert (!w[p][4].v);
        for (int n = 0; n < 3 * N; n++) begin
            ent_t x;
            x = q[n / 3][n % 3];
            if (4'(n / 3) >= count) assert (!x.o.v);
            for (int m = 0; m < n; m++) if (x.o.v && q[m / 3][m % 3].o.v) assert (x.o.tag != q[m / 3][m % 3].o.tag);
            if (x.o.v && x.ar && x.o.av && !x.o.a.ind && x.o.a.p == f_r) assert (f_done);
            if (x.o.v && x.br && x.o.bv && !x.o.b.ind && x.o.b.p == f_r) assert (f_done);
            // Picked one clock ago and not called back: it does not go again
            for (int p = 0; p < 3; p++) if (x.o.v && x.out && pick[p].v && pick[p].o.tag == x.o.tag) assert (pick[p].own && back[x.on]);
        end
        for (int p = 0; p < 3; p++) if (pick[p].v) begin
            // Operands exist, or come in this clock
            if (pick[p].o.av && !pick[p].own && !pick[p].o.a.ind && pick[p].o.a.p == f_r) assert (f_now);
            if (pick[p].o.bv && !pick[p].own && !pick[p].o.b.ind && pick[p].o.b.p == f_r) assert (f_now);
            assert (!killed(pick[p].o.tag, kill));
            for (int j = 0; j < p; j++) if (pick[j].v) assert (pick[j].o.tag != pick[p].o.tag);
        end
        // The place that a result will use is free
        for (int p = 0; p < 3; p++) for (int l = 2; l <= 4; l += 2)
            if (pick[p].v && !pick[p].own && fclocks(pick[p].o.fop, pick[p].o.pop) == 3'(l)) assert (!w[p][l].v && !(p == 1 && take));
    end
`endif
    (* keep *) logic cov;                       // three at once, from three lines, one called back before
    logic f_back;
    always_ff @(posedge clk) f_back <= rst_n && (f_back || (back[1] && w[1][1].new_));
    assign cov = past && f_back && pick[0].v && pick[1].v && pick[2].v && pick[0].o.tag.line != pick[1].o.tag.line && pick[1].o.tag.line != pick[2].o.tag.line && pick[0].o.tag.line != pick[2].o.tag.line;
`endif
endmodule
