// ALIGN1: three buffers of one quadword, from which up to three complete instructions leave per clock.
//
// OPT p. 219. An instruction may lie in all three buffers. One of the vector path leaves alone.
module k7_align1
    import k7_pkg::*;
(
    input  logic        clk, rst_n, flush,
    input  logic        one,                // one instruction alone
    input  logic [1:0]  in_v,
    input  quad_t [1:0] in,
    output logic [1:0]  room,
    output insn_t [2:0] out,
    input  logic        ready
);
    quad_t [2:0] q;
    logic  [1:0] n;                         // buffers in use, from 0 on

    // The buffers as one row of bytes
    logic [23:0]      v, s, e, f;
    logic [23:0][7:0] b;
    always_comb
        for (int i = 0; i < 24; i++) begin
            v[i] = 2'(i / 8) < n && 3'(i) >= q[i / 8].lo && 3'(i) <= q[i / 8].hi;
            s[i] = q[i / 8].s[i % 8];
            e[i] = q[i / 8].e[i % 8];
            f[i] = q[i / 8].f[i % 8];
            b[i] = q[i / 8].b[i % 8];
        end

    logic [2:0]      full, over;           // complete; more than 15 bytes
    logic [2:0][4:0] from, to;
    always_comb begin
        logic [23:0] left;
        left = v;
        for (int k = 0; k < 3; k++) begin
            from[k] = '0; to[k] = '0; full[k] = 1'b0;
            for (int i = 23; i >= 0; i--) begin
                if (left[i]) from[k] = 5'(i);
                if (left[i] && e[i]) begin to[k] = 5'(i); full[k] = 1'b1; end
            end
            for (int i = 0; i < 24; i++) if (5'(i) <= to[k]) left[i] = 1'b0;
            if (!full[k]) left = '0;
            // A byte that could not be fetched may be the sixteenth
            over[k] = to[k] - from[k] > 5'd15 || (to[k] - from[k] == 5'd15 &&
                !(q[to[k][4:3]].exc != X_NONE && to[k][2:0] == q[to[k][4:3]].hi));
        end
    end

    logic lost;                             // no end where there must be one
    assign lost = n != 2'd0 && (full[0] ? over[0] : n == 2'd3 || 5'({n - 2'd1, q[n - 2'd1].hi}) - from[0] >= 5'd14);

    logic       ok;
    logic [1:0] used;                       // buffers that become empty
    logic       part;
    logic [2:0] part_lo;
    always_comb begin
        logic [4:0] behind;
        logic [1:0] at;
        logic       run;
        logic [4:0] tail;
        logic [23:0] pf;                    // functional bits in front of the last byte
        logic [23:0][7:0] row;
        pf = '0; row = '0; run = 1'b0; tail = '0;
        ok = 1'b1; behind = '0; at = '0;
        for (int k = 0; k < 3; k++) begin
            quad_t a, z;
            a = q[from[k][4:3]];
            z = q[to[k][4:3]];
            out[k] = '0;
            out[k].eip = a.eip + 32'(from[k][2:0]);
            out[k].cl  = a.cl;
            out[k].len = 4'(to[k] - from[k] + 5'd1);
            // A byte that could not be fetched does not count
            out[k].exc = to[k][2:0] == z.hi ? z.exc : X_NONE;
            if (out[k].exc != X_NONE) out[k].len = out[k].len - 4'd1;
            out[k].vec = f[to[k]] && out[k].exc == X_NONE;
            out[k].bad = !s[from[k]] && !(a.exc != X_NONE && from[k][2:0] == a.hi);
            out[k].taken  = z.taken && to[k][2:0] == z.hi;
            out[k].target = z.target;
            row = b >> {from[k], 3'd0};
            out[k].b = row[14:0];
            pf = (f & ~(24'hffffff << to[k])) >> from[k];
            run = 1'b1;
            for (int i = 0; i < 14; i++) begin
                if (!pf[i]) run = 1'b0;
                if (run) out[k].npfx = 4'(i + 1);
            end
            ok = ok && full[k] && !over[k] && !(k != 0 && (one || out[k].vec || out[0].vec));
            out[k].v = ok;
            if (ok) behind = to[k] + 5'd1;
        end
        if (lost) begin out[0].v = 1'b1; out[0].bad = 1'b1; behind = 5'd1; end
        // What stays
        used = 2'd0; part = 1'b0; part_lo = '0;
        if (ready && behind != 5'd0) begin
            tail = behind - 5'd1;
            at = tail[4:3];
            if (tail[2:0] == q[at].hi) used = at + 2'd1;
            else begin used = at; part = 1'b1; part_lo = behind[2:0]; end
        end
        room = 2'd3 - (n - used) > 2'd2 ? 2'd2 : 2'd3 - (n - used);
    end

    quad_t [2:0] q_n;
    logic [1:0]  n_n;
    always_comb begin
        q_n = q;
        for (int i = 0; i < 3; i++) if (i + 32'(used) < 3) q_n[i] = q[i + 32'(used)];
        if (part) q_n[0].lo = part_lo;
        n_n = n - used;
        for (int i = 0; i < 2; i++)
            if (in_v[i] && 2'(i) < room) begin q_n[n_n] = in[i]; n_n = n_n + 2'd1; end
    end
    always_ff @(posedge clk) begin
        if (!rst_n || flush) n <= '0;
        else n <= n_n;
        q <= q_n;
    end

`ifdef FORMAL
 `ifndef F_PART
  `define F_PART 3
 `endif
    // Each instruction leaves once, in order, with its own bytes. Memory is one arbitrary byte `f_b` at an arbitrary
    // address `f_a`, with the end bit `f_e`: what the inputs happen to be during reset
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    logic [31:0] f_a, f_next, f_start;
    logic [7:0]  f_b;
    logic        f_e, f_any, f_dead;            // f_any: `f_last` is the last piece that came in
    quad_t       f_last;
    always_ff @(posedge clk) begin
        if (!rst_n) {f_a, f_b, f_e} <= {in[0].eip, in[0].b[0], in[0].e[0]};
        if (!rst_n || flush) begin
            f_start <= in[1].eip; f_next <= in[1].eip; f_any <= 1'b0; f_dead <= 1'b0;
        end else begin
            for (int i = 0; i < 2; i++) if (in_v[i] && 2'(i) < room) begin f_last <= in[i]; f_any <= 1'b1; end
            if (ready && lost) f_dead <= 1'b1;
            if (ready) for (int k = 0; k < 3; k++) if (out[k].v)
                f_next <= out[k].taken ? out[k].target : out[k].eip + 32'(out[k].len);
        end
    end
    always_comb begin
        if (in_v[1]) assume (in_v[0] && piece_link(in[0], in[1]));
        if (in_v[0]) assume (f_any ? piece_link(f_last, in[0]) : in[0].eip + 32'(in[0].lo) == f_start);
        for (int i = 0; i < 2; i++) if (in_v[i]) assume (piece_ok(in[i]) && piece_data(in[i], f_a, f_b, f_e));
    end
    quad_t f_tail;
    always_comb begin
        f_tail = q[n - 2'd1];
        f_tail.lo = f_last.lo;
    end
    // Six proofs. If the invariants hold in a clock, F_PART 0 to 2 show what leaves in each place in this clock, and
    // from both follow the invariants in the next clock: 3 and 4 those of the buffers, 5 the address. They hold after a flush
    logic f_buf, f_seq, f_inv, f_chain, f_was, f_out;
    always_ff @(posedge clk) f_was <= !past || f_dead || (f_inv && (lost || f_chain));
    always_comb begin
        // The buffers
        f_seq = 1'b1;
        f_buf = n == 2'd0 || (f_any && f_tail == f_last);
        for (int i = 0; i < 3; i++) if (2'(i) < n) begin
            f_buf = f_buf && piece_ok(q[i]) && piece_data(q[i], f_a, f_b, f_e);
            if (i < 2 && 2'(i + 1) < n) f_buf = f_buf && piece_link(q[i], q[i + 1]);
        end
        if (!(f_any && f_last.exc != X_NONE && n == 2'd0))
            f_seq = f_next == (n != 2'd0 ? q[0].eip + 32'(q[0].lo) : f_any ? piece_next(f_last) : f_start);
        f_inv = f_buf && f_seq;
        f_chain = !out[0].v || out[0].eip == f_next;
        for (int k = 1; k < 3; k++)
            if (out[k].v)
                f_chain = f_chain && out[k - 1].v &&
                    out[k].eip == (out[k - 1].taken ? out[k - 1].target : out[k - 1].eip + 32'(out[k - 1].len));
        f_out = past && !f_dead && `F_PART < 3;
        if (past && !f_dead) begin
            if (`F_PART < 3) assume (f_inv);
            else assume (f_was);
            if (`F_PART == 3) assert (n == 2'd0 || (f_any && f_tail == f_last));
            if (`F_PART == 4) assert (f_buf);
            if (`F_PART == 5) assert (f_seq);
        end
        // What leaves
        if (f_out && !lost) begin
            assert (f_chain);
            for (int k = 0; k < 3; k++) if (k == `F_PART && out[k].v) begin
                logic [31:0] i;
                i = f_a - out[k].eip;
                if (i < 32'(out[k].len)) begin
                    assert (out[k].b[i[3:0]] == f_b);
                    if (i + 32'd1 < 32'(out[k].len)) assert (!f_e);
                    else assert (f_e || out[k].taken || out[k].exc != X_NONE);
                end
                if (k > 0) assert (!out[k].vec && !out[0].vec);
            end
        end
    end
    (* keep *) logic cov;                       // three at once, the first from two buffers, the last one behind a branch
    assign cov = past && !lost && out[2].v && from[0][4:3] == 2'd0 && to[0][4:3] == 2'd1 && out[1].taken && ready;
`endif
endmodule
