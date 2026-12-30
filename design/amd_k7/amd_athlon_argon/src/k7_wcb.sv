// Write buffers: four of 64 bytes for all stores that are not write-back (specification 9.7).
//
// OPT table 9 says when a buffer closes, table 10 how it is sent.
module k7_wcb
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    // A store: up to eight bytes. It enters if `w_ok`
    input  logic              w_v,
    input  comb_t             w_kind,
    input  logic              w_io,
    input  logic [35:3]       w_a,
    input  logic [7:0]        w_be,
    input  logic [63:0]       w_d,
    output logic              w_ok, w_fits,     // w_fits: it goes to the open buffer
    input  logic              close,
    output logic [3:0]        h_v,              // lines that are held
    output pline_t [3:0]      h_line,
    output logic              open,             // the newest buffer still takes stores
    output pline_t            open_line,
    output logic              strict, empty,    // strict: a store that others must see before later ones
    output logic              room,
    // The L2 changes its copy first (WT)
    output logic              mg_v,
    output logic [35:3]       mg_a,
    output logic [7:0]        mg_be,
    output logic [63:0]       mg_d,
    input  logic              mg_done,
    // Writes of the unit for uncached accesses, between two commands
    input  logic              x_v,
    input  part_t             x,
    input  logic [2:0]        x_n,
    input  logic [7:0]        x_be,
    input  logic [63:0]       x_d,
    output logic              x_go,
    // To the system: a command stays until its last quadword is taken
    output logic              pw_v,
    output logic              pw_strict,        // not WC
    output part_t             pw,
    output logic [2:0]        pw_n,             // this quadword
    output logic [7:0]        pw_be,
    output logic [63:0]       pw_d,
    output logic              pw_last,
    input  logic              pw_ready
);
    typedef struct packed {
        comb_t       k;
        logic        io, closed;
        pline_t      line;
        logic [63:0] be;
    } buf_t;
    buf_t [3:0]    b;
    logic [511:0]  d [4];
    logic [1:0]    head, last;                  // `last`: the newest one
    logic [2:0]    n;
    logic [4:0]    timer;
    logic [7:0]    sent;                        // quadwords of the oldest buffer
    logic          merged, mid;                 // mid: inside a command

    // ---- In ----
    buf_t        o;                             // the open one
    logic [7:0]  o_be;                          // of the store's quadword
    logic        next;                          // WT: right behind the last byte
    logic [63:0] be_n;
    always_comb begin
        last  = head + n[1:0] - 2'd1;
        o     = b[last];
        o_be  = o.be[8 * w_a[5:3] +: 8];
        next  = o_be != '0 && (w_be & o_be) == '0 && (({1'b0, o_be} + 9'(o_be & -o_be)) & {1'b0, w_be & -w_be}) != '0;
        w_fits = n != 3'd0 && !o.closed && o.k == w_kind && o.io == w_io && o.line == w_a[35:6] && !close &&
                 (w_kind == B_WC || (w_kind == B_WT && next));
        w_ok  = w_fits || !n[2];
        be_n  = (w_fits ? o.be : '0) | (64'(w_be) << {w_a[5:3], 3'd0});
        for (int i = 0; i < 4; i++) begin
            h_v[i]    = 3'(2'(2'(i) - head)) < n;
            h_line[i] = b[i].line;
        end
        strict = 1'b0;
        for (int i = 0; i < 4; i++) if (h_v[i] && b[i].k != B_WC) strict = 1'b1;
        empty = n == 3'd0;
        open  = !empty && !o.closed;
        open_line = o.line;
        room  = !n[2];
    end

    // ---- Out ----
    buf_t         h;
    logic [511:0] hd;
    logic [7:0]   fq, eq, left, own;            // full, empty; own: quadwords of this command
    logic [15:0]  fd, ed;
    logic         go, free;
    logic [2:0]   q;
    always_comb begin
        h = b[head]; hd = d[head];
        for (int i = 0; i < 8; i++) begin fq[i] = h.be[8 * i +: 8] == 8'hff; eq[i] = h.be[8 * i +: 8] == 8'h00; end
        for (int i = 0; i < 16; i++) begin fd[i] = h.be[4 * i +: 4] == 4'hf; ed[i] = h.be[4 * i +: 4] == 4'h0; end
        left = ~eq & ~sent;
        q = '0;
        for (int i = 7; i >= 0; i--) if (left[i]) q = 3'(i);
        own = 8'd1 << q;
        pw  = part_of({h.line, q}, h.be[8 * q +: 8], h.io);
        if ((fq | eq) == '1) begin pw = '{cmd: P_QWS, a: {h.line, 3'd0}, mask: fq, io: h.io}; own = '1; end
        else if ((fd | ed) == '1) begin
            pw = '{cmd: P_LWS, a: {h.line, q[2], 2'd0}, mask: q[2] ? fd[15:8] : fd[7:0], io: h.io}; own = q[2] ? 8'hf0 : 8'h0f;
        end
        pw_n    = q;
        pw_be   = h.be[8 * q +: 8];
        pw_d    = hd[64 * q +: 64];
        pw_last = (left & own & ~(8'd1 << q)) == '0;
        go      = n != 3'd0 && h.closed && (h.k != B_WT || merged);
        x_go    = x_v && !mid && pw_ready;
        pw_v    = go; pw_strict = h.k != B_WC || (x_v && !mid);
        if (x_v && !mid) begin pw_v = 1'b1; pw = x; pw_n = x_n; pw_be = x_be; pw_d = x_d; pw_last = 1'b1; end
        free    = go && pw_ready && !(x_v && !mid) && (left & ~(8'd1 << q)) == '0;
        mg_v    = n != 3'd0 && h.closed && h.k == B_WT && !merged;
        mg_a    = {h.line, q};
        mg_be   = h.be[8 * q +: 8];
        mg_d    = hd[64 * q +: 64];
    end

    always_ff @(posedge clk) begin
        timer <= timer - 5'(timer != '0);
        if (n != 3'd0 && (close || (o.k == B_WT && timer == '0))) b[last].closed <= 1'b1;
        if (w_v && !w_fits && n != 3'd0) b[last].closed <= 1'b1;            // also if there is no room yet
        if (w_v && w_ok) begin
            logic [1:0] i;
            i = w_fits ? last : last + 2'd1;
            b[i] <= '{k: w_kind, io: w_io, line: w_a[35:6], be: be_n,
                      closed: w_kind == B_ONE || be_n == '1 || (w_kind == B_WT && w_be[7])};
            for (int k = 0; k < 8; k++) if (w_be[k]) d[i][64 * w_a[5:3] + 8 * k +: 8] <= w_d[8 * k +: 8];
            timer <= 5'd15;
        end
        if (mg_done) merged <= 1'b1;
        if (go && pw_ready && !(x_v && !mid)) begin mid <= !pw_last; sent[q] <= 1'b1; end
        if (free) begin head <= head + 2'd1; sent <= '0; merged <= 1'b0; end
        n <= n + 3'(w_v && w_ok && !w_fits) - 3'(free);
        if (!rst_n) begin head <= '0; n <= '0; sent <= '0; merged <= 1'b0; mid <= 1'b0; end
    end

`ifdef FORMAL
`ifndef F_PART
`define F_PART 0
`endif
    // One arbitrary byte of quadword F_PART, and the last store to it: it leaves once for each buffer that has it, and the last time with its value
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    logic [35:0] f_a;
    logic [32:0] f_r;
    assign f_a = {f_r[32:3], 3'(`F_PART), f_r[2:0]};
    logic [7:0]  f_d;                           // what memory gets
    logic        f_wait;                        // written, and memory does not have it yet
    logic        f_out;                         // the byte leaves in this clock
    logic [7:0]  f_val;
    logic        f_in;
    logic [3:0]  f_has;
    logic        f_last;                        // no younger buffer has the byte
    always_comb begin
        assume (rst_n == past);
        assume (!w_v || (w_be != '0 && w_kind inside {B_ONE, B_WC, B_WT}));
        assume (!x_v);
        assume (!mg_done || mg_v);
        f_in  = w_v && w_ok && w_a == f_a[35:3] && w_be[f_a[2:0]];
        f_out = pw_v && pw_ready && {h.line, pw_n} == f_a[35:3] && pw_be[f_a[2:0]];
        f_val = pw_d[8 * f_a[2:0] +: 8];
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin f_r <= {w_a[35:6], x_n}; f_wait <= 1'b0; end
        else if (f_in) begin f_wait <= 1'b1; f_d <= w_d[8 * f_a[2:0] +: 8]; end
        else if (f_out && f_last) f_wait <= 1'b0;
    end
    always_comb begin
        for (int i = 0; i < 4; i++) f_has[i] = h_v[i] && b[i].line == f_a[35:6] && b[i].be[f_a[5:0]] && !(2'(i) == head && sent[f_a[5:3]]);
        f_last = (f_has & ~(4'd1 << head)) == '0;
    end
    always_comb if (past && rst_n) begin
        assert (n <= 3'd4);
        assert (f_wait == (f_has != '0));                                       // once, and not lost
        if (f_out) assert (f_has[head]);
        if (f_out && f_last) assert (f_val == f_d);
        if (pw_v) begin                                                         // the command says the same as the bytes
            if (pw.cmd == P_QWS) assert (pw.mask[pw_n] && pw_be == 8'hff);
            if (pw.cmd == P_LWS) assert (pw.a[5] == pw_n[2] && pw_be == {{4{pw.mask[{pw_n[1:0], 1'b1}]}}, {4{pw.mask[{pw_n[1:0], 1'b0}]}}});
            if (pw.cmd == P_BYTES) assert (pw.a[5:3] == pw_n && pw_be == pw.mask);
            assert (pw_be != '0);
        end
        // Only the newest buffer can be open, and only WC in more than one quadword
        for (int i = 0; i < 4; i++) if (h_v[i] && 2'(i) != last) assert (b[i].closed);
        // For the induction: the youngest buffer with the byte has the last value; only a closed buffer is on its way
        for (int k = 0; k < 4; k++) begin
            logic [1:0] i;
            logic       young;
            i = head + 2'(k); young = f_has[i];
            for (int j = k + 1; j < 4; j++) if (f_has[2'(head + 2'(j))]) young = 1'b0;
            if (young) assert (d[i][8 * f_a[5:0] +: 8] == f_d);
        end
        if (sent != '0) assert (n != 3'd0 && h.closed);
        if (n != 3'd0) assert (left != '0);
        for (int i = 0; i < 4; i++) if (h_v[i]) assert (b[i].be != '0);
    end
    (* keep *) logic cov;
    assign cov = past && f_out && !f_last && pw.cmd == P_LWS;
`endif
endmodule
