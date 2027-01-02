// SCAN: two windows of 16 bytes from the fetch, cut into quadwords with at most three instruction ends each.
//
// OPT p. 209: at most three instructions occupy a quadword in ALIGN1. A quadword with more is given again, from the
// next instruction on. The second window makes two quadwords per clock possible when one of the first remains.
module k7_scan
    import k7_pkg::*;
(
    input  logic        clk, rst_n, flush,
    input  logic        in_v,
    input  win_t        in,
    output logic        in_ready,
    output logic [1:0]  out_v,              // out[1] only with out[0]
    output quad_t [1:0] out,
    input  logic [1:0]  room                // how many are taken
);
    win_t [1:0] w;
    logic [1:0] v;

    // The next piece of a window, and whether it is the last
    function automatic void cut(input win_t x, output quad_t p, output logic done, output logic [3:0] next);
        logic [2:0] end_at, third;
        logic [2:0] n;
        logic [3:0] base;
        base  = {x.first[3], 3'd0};
        p     = '0;
        p.eip = x.eip + 32'(base);
        p.cl  = x.cl;
        for (int i = 0; i < 8; i++) begin
            p.b[i] = x.b[base | 4'(i)];
            p.s[i] = x.s[base | 4'(i)];
            p.e[i] = x.e[base | 4'(i)];
            p.f[i] = x.f[base | 4'(i)];
        end
        end_at = x.last[3] == x.first[3] ? x.last[2:0] : 3'd7;
        // Nothing may continue behind a predicted branch; ALIGN2 finds out if this is no end. A byte that could not be
        // fetched ends the instruction in front of it
        if (end_at == x.last[2:0] && x.last[3] == x.first[3] && (x.taken || x.exc != X_NONE)) p.e[end_at] = 1'b1;
        // With a fourth end the piece stops behind the third
        n = 3'd0; third = 3'd7;
        for (int i = 0; i < 8; i++)
            if (i >= 32'(x.first[2:0]) && i <= 32'(end_at) && p.e[i] && !n[2]) begin
                n = n + 3'd1;
                if (n == 3'd3) third = 3'(i);
            end
        if (n[2]) end_at = third;
        p.lo     = x.first[2:0];
        p.hi     = end_at;
        done     = {x.first[3], end_at} == x.last;
        p.taken  = x.taken && done;
        p.target = x.target;
        p.exc    = done ? x.exc : X_NONE;
        next = {x.first[3], end_at} + 4'd1;
    endfunction

    quad_t      p0, p1a, p1b;
    logic       done0, done1a, done1b;
    logic [3:0] next0, next1a, next1b;
    win_t       rest;
    always_comb begin
        cut(w[0], p0, done0, next0);
        rest = w[0];
        rest.first = next0;
        cut(rest, p1a, done1a, next1a);
        cut(w[1], p1b, done1b, next1b);
        out[0] = p0;
        out[1] = done0 ? p1b : p1a;
        out_v  = {v[0] && (!done0 || v[1]), v[0]};
    end

    win_t [1:0] w_n;
    logic [1:0] v_n;
    always_comb begin
        w_n = w; v_n = v;
        if (room != 2'd0 && out_v[0]) begin
            if (!done0) w_n[0].first = next0;
            else begin w_n[0] = w[1]; v_n = {1'b0, v[1]}; end
            if (room == 2'd2 && out_v[1]) begin
                if (!done0) begin
                    if (!done1a) w_n[0].first = next1a;
                    else begin w_n[0] = w[1]; v_n = {1'b0, v[1]}; end
                end else begin
                    if (!done1b) w_n[0].first = next1b;
                    else v_n = 2'b00;
                end
            end
        end
        in_ready = !v_n[1];
        if (in_v && in_ready) begin
            w_n[v_n[0]] = in;
            v_n[v_n[0]] = 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n || flush) v <= '0;
        else v <= v_n;
        w <= w_n;
    end

`ifdef FORMAL
    // The pieces are the bytes of the windows, once and in order, with at most three ends: the contract in k7_pkg.sv
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    logic [31:0] f_a, f_start;
    logic [7:0]  f_b;
    logic        f_e, f_any, f_out;
    win_t        f_in;                          // the last window that came in
    quad_t       f_last;                        // the last piece that left
    function automatic logic [31:0] w_next(win_t x);
        return x.taken ? x.target : x.eip + 32'(x.last) + 32'd1;
    endfunction
    function automatic logic w_link(win_t x, win_t y);
        return x.exc == X_NONE && y.eip + 32'(y.first) == w_next(x) && (x.taken || (x.last == 4'd15 && y.first == 4'd0));
    endfunction
    function automatic logic w_data(win_t x);
        logic [31:0] i;
        i = f_a - x.eip;
        return i > 32'(x.last) || i < 32'(x.first) || (i == 32'(x.last) && x.exc != X_NONE) ||
            (x.b[i[3:0]] == f_b && x.e[i[3:0]] == f_e);
    endfunction
    always_ff @(posedge clk) begin
        if (!rst_n) {f_a, f_b, f_e} <= {in.eip, in.b[0], in.e[0]};
        if (!rst_n || flush) begin f_start <= in.eip; f_any <= 1'b0; f_out <= 1'b0; end
        else begin
            if (in_v && in_ready) begin f_in <= in; f_any <= 1'b1; end
            for (int i = 0; i < 2; i++) if (out_v[i] && 2'(i) < room) begin f_last <= out[i]; f_out <= 1'b1; end
        end
    end
    always_comb begin
        assume (room != 2'd3);
        if (in_v) begin
            assume (in.first <= in.last && w_data(in) && !(in.taken && in.exc != X_NONE));
            assume (f_any ? w_link(f_in, in) : in.eip + 32'(in.first) == f_start);
        end
    end
    win_t f_tail;
    always_comb begin
        f_tail = v[1] ? w[1] : w[0];
        f_tail.first = f_in.first;
    end
    always_comb if (past) begin
        assert (v != 2'b10);
        if (v[0]) assert (f_any && f_tail == f_in);
        if (v[1]) assert (w_link(w[0], w[1]) && w[1].first <= w[1].last && w_data(w[1]));
        if (v[0]) assert (w[0].first <= w[0].last && w_data(w[0]) && !(w[0].taken && w[0].exc != X_NONE));
        if (v[1]) assert (!(w[1].taken && w[1].exc != X_NONE));
        // The next piece belongs to the one that left last
        if (f_out && v[0])
            assert (f_last.exc == X_NONE && w[0].eip + 32'(w[0].first) == piece_next(f_last) &&
                    (f_last.e[f_last.hi] || (f_last.hi == 3'd7 && w[0].first[2:0] == 3'd0)));
        if (f_out && !v[0]) assert (f_any && f_last.exc == f_in.exc && piece_next(f_last) == w_next(f_in) &&
                                    (f_in.taken ? f_last.e[f_last.hi] : f_last.hi == f_in.last[2:0]));
        if (!f_out) assert (v[0] ? w[0].eip + 32'(w[0].first) == f_start : !f_any);
        for (int i = 0; i < 2; i++) if (out_v[i]) begin
            logic [2:0] ends;
            ends = '0;
            for (int j = 0; j < 8; j++) if (3'(j) >= out[i].lo && 3'(j) <= out[i].hi && out[i].e[j] && !ends[2]) ends = ends + 3'd1;
            assert (!ends[2] && piece_ok(out[i]) && piece_data(out[i], f_a, f_b, f_e));
        end
        if (out_v[1]) assert (piece_link(out[0], out[1]));
        if (out_v[0] && f_out) assert (piece_link(f_last, out[0]));
    end
    (* keep *) logic cov;                       // the second piece from the second window, with a fault
    assign cov = past && out_v == 2'b11 && f_out && v[1] && out[1].exc != X_NONE && out[0].taken;
`endif
endmodule
