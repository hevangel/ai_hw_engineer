// Stack map and renaming, STKREN and REGREN: clocks 7 and 8 (specification 13.3).
//
// This is the copy of the map for the instructions that enter. The other one, of what has retired, is in k7_fstat.sv.
module k7_fmap
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  logic               disp,
    input  logic [4:0]         line,
    input  mop_t [2:0]         mop,
    input  kill_t              kill,
    input  logic               restore,         // nothing is in flight: take the other copy
    input  fst_top_t           arch,
    input  fname_t [15:0]      arch_map,
    input  preg_t [LINES-1:0][2:0] own,         // the register of each place of the ICU
    // For retirement, when the line enters
    output logic               note_v,
    output logic [4:0]         note_line,
    output fstk_t [2:0]        note,
    // To the scheduler, in clock 9
    output logic [1:0]         busy,            // lines on the way
    output logic               out_v,
    output fop_t [2:0]         out
);
    // ---- Clock 7 ----
    logic        a_v, b_v;
    logic [4:0]  a_line, b_line;
    fstk_t [2:0] a;
    fop_t [2:0]  a_op, b_op, c_op;
    fst_top_t    now, now_n;
    fstep_t [2:0] st;
    function automatic fstk_t stack(mop_t m);
        return '{v: m.v && m.fp && m.exc == X_NONE, dv: m.fdv && m.fop != F_XCH, av: m.fav, bv: m.fbv, push: m.fpush, pop: m.fpop, d: m.fd, a: m.fa, b: m.fb,
                 fop: m.fop};
    endfunction
    logic [2:0] fp;
    always_comb for (int k = 0; k < 3; k++) fp[k] = mop[k].v && mop[k].fp && mop[k].exc == X_NONE;
    always_ff @(posedge clk) begin
        a_v    <= disp && fp != '0;
        a_line <= line;
        for (int k = 0; k < 3; k++) begin
            a[k] <= stack(mop[k]);
            a_op[k] <= '{v: fp[k], tag: '{line: line, place: 2'(k)}, fop: mop[k].fop, pipe: mop[k].pipe, st: mop[k].st, pop: mop[k].fpop != 2'd0, msz: mop[k].msz,
                         k: mop[k].imm[2:0], av: mop[k].fav && mop[k].fop != F_XCH, bv: mop[k].fbv && mop[k].fop != F_XCH, ma: mop[k].ld && mop[k].ma, mb: mop[k].ld && !mop[k].ma, su: 1'b0, so: 1'b0,
                         dv: mop[k].fdv && mop[k].fop != F_XCH, d: '0, a: '0, b: '0};
        end
        if (!rst_n) a_v <= 1'b0;
    end
    always_comb begin
        now_n = now;
        for (int k = 0; k < 3; k++) begin
            st[k] = fstep(a[k], now_n);
            if (a_v) now_n = st[k].t;
        end
    end
    assign note_v = disp;
    assign note_line = line;
    always_comb for (int k = 0; k < 3; k++) note[k] = stack(mop[k]);

    // ---- Clock 8 ----
    fstk_t [2:0]     b;                         // with registers R0 to R7 in place of ST(i)
    fname_t [15:0]   map, map_n;
    always_ff @(posedge clk) begin
        now    <= now_n;
        b_v    <= a_v;
        b_line <= a_line;
        b_op   <= a_op;
        b      <= a;
        for (int k = 0; k < 3; k++) begin
            {b[k].d, b[k].a, b[k].b} <= {st[k].d, st[k].a, st[k].b};
            {b_op[k].su, b_op[k].so} <= {st[k].su, st[k].so};
            if (killed(a_op[k].tag, kill)) begin b[k].v <= 1'b0; b_op[k].v <= 1'b0; end
        end
        if (restore) now <= arch;
        if (!rst_n) begin b_v <= 1'b0; now <= arch; end
    end
    // An empty register that FXCH reads becomes the indefinite NaN. Which ones are empty is worked out again: clock 7 has only told the operation
    logic [2:0][1:0] bare;
    logic [2:0][1:0] bare_n;
    always_comb begin
        fst_top_t t;
        t = now;
        bare_n = '0;
        for (int k = 0; k < 3; k++) begin
            bare_n[k] = {t.emp[st[k].b[2:0]], t.emp[st[k].a[2:0]]};
            t = st[k].t;
        end
    end
    always_ff @(posedge clk) bare <= bare_n;
    always_comb begin
        map_n = map;
        c_op  = b_op;
        for (int k = 0; k < 3; k++) begin
            fname_t x, y;
            x = map_n[b[k].a];
            y = map_n[b[k].b];
            c_op[k].a = x; c_op[k].b = y;
            c_op[k].d = own[b_line][k];
            if (b_v && b[k].v) begin
                if (b[k].fop == F_XCH) begin
                    map_n[b[k].a] = '{ind: y.ind || bare[k][1], p: y.p};
                    map_n[b[k].b] = '{ind: x.ind || bare[k][0], p: x.p};
                end else if (b[k].dv) map_n[b[k].d] = '{ind: 1'b0, p: own[b_line][k]};
            end
        end
    end

    // ---- Clock 9 ----
    always_ff @(posedge clk) begin
        map   <= map_n;
        out_v <= b_v;
        out   <= c_op;
        for (int k = 0; k < 3; k++) if (killed(b_op[k].tag, kill)) out[k].v <= 1'b0;
        if (restore) map <= arch_map;
        if (!rst_n) begin out_v <= 1'b0; map <= arch_map; end
    end
    assign busy = 2'(a_v) + 2'(b_v) + 2'(out_v);
endmodule
