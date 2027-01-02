// What has retired: stack, map, status and control word, and the register that each place of the ICU owns (specification 13.3, 13.7, 13.8).
//
// A MacroOp that retires gives its register to the stack and keeps the one that it replaces. After a result below the range this
// module lets FSTORE finish the number, while nothing is in flight.
module k7_fstat
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
`ifdef FORMAL
    input  preg_t              f_any,           // free: a register; registers of the stack and a new top, whatever the operation is
    input  fstep_t [2:0]       f_step,
`endif
    // What a line that enters will do
    input  logic               note_v,
    input  logic [4:0]         note_line,
    input  fstk_t [2:0]        note,
    input  fout_t [2:0]        res,             // from the pipes
    // Retirement
    input  logic [2:0]         ret,
    input  logic [4:0]         ret_line,
    input  fcw_t               cw_new,          // of FLDCW
    output fst_top_t           top,
    output fname_t [15:0]      map,
    output preg_t [LINES-1:0][2:0] own,
    output fcw_t               cw,
    output logic [15:0]        sw,
    output logic               es,              // an exception that is not masked waits
    // A number below the range
    output logic               fix_v, fix64,
    output preg_t              fix_d,
    output logic               busy             // nothing may be dispatched
);
    fstk_t [LINES-1:0][2:0] ops;
    fst_t  [LINES-1:0][2:0] st;
    logic [6:0] f;                              // SF P U O Z D I
    logic [3:0] cc;                             // C3 to C0
    assign es = (f[5:0] & ~cw.m) != '0;
    assign sw = {es, cc[3], top.top, cc[2:0], es, f};

    fst_top_t      top_n;
    fname_t [15:0] map_n;
    preg_t [2:0]   own_n;
    fcw_t          cw_n;
    logic [6:0]    f_n;
    logic [3:0]    cc_n;
    logic          fix_n, fix64_n;
    preg_t         fix_dn;
`ifdef FORMAL
    fname_t [3:0][15:0]          map_s;         // after none, one, two and three places
    preg_t  [3:0][2:0]           own_s;
`endif
    always_comb begin
        top_n = top; map_n = map; own_n = own[ret_line]; cw_n = cw; f_n = f; cc_n = cc;
        fix_n = 1'b0; fix64_n = 1'b0; fix_dn = '0;
`ifdef FORMAL
        map_s[0] = map_n; own_s[0] = own_n;
`endif
        for (int k = 0; k < 3; k++) begin
            fstk_t  o;
            fst_t   s;
            fstep_t t;
            fname_t x, y;
            o = ops[ret_line][k];
            s = st[ret_line][k];
`ifdef FORMAL
            t = f_step[k];
`else
            t = fstep(o, top_n);
`endif
            x = map_n[t.a];
            y = map_n[t.b];
            if (ret[k] && o.v) begin
                f_n = f_n | s.f;
                if (s.c1_we) cc_n[1] = s.c1;
                if (s.ccm[2]) cc_n[3] = s.cc[2];
                if (s.ccm[1]) cc_n[2] = s.cc[1];
                if (s.ccm[0]) cc_n[0] = s.cc[0];
                if (!s.drop) begin
                    if (o.fop == F_XCH) begin
                        map_n[t.a] = '{ind: y.ind || top_n.emp[t.b[2:0]], p: y.p};
                        map_n[t.b] = '{ind: x.ind || top_n.emp[t.a[2:0]], p: x.p};
                    end else if (o.dv) begin
                        own_n[k] = map_n[t.d].p;
                        map_n[t.d] = '{ind: 1'b0, p: own[ret_line][k]};
                    end
                    top_n = t.t;
                end
                if (s.fix) begin fix_n = 1'b1; fix64_n = s.fix64; fix_dn = own[ret_line][k]; end
                if (o.fop == F_LDCW) cw_n = cw_new;
                if (o.fop == F_CLEX) f_n = '0;
                if (o.fop == F_INIT) begin cw_n = '{x: 1'b0, rc: 2'd0, pc: 2'd3, m: '1}; f_n = '0; cc_n = '0; end
            end
`ifdef FORMAL
            map_s[k + 1] = map_n; own_s[k + 1] = own_n;
`endif
        end
    end

    // One clock for the pipes to forget everything, then FSTORE
    logic wait_, run;
    assign fix_v = wait_;
    assign busy  = wait_ || run;
    always_ff @(posedge clk) begin
        if (note_v) ops[note_line] <= note;
        for (int p = 0; p < 3; p++) if (res[p].v && !res[p].own) st[res[p].tag.line][res[p].tag.place] <= res[p].s;
        top <= top_n; map <= map_n; cw <= cw_n; f <= f_n; cc <= cc_n;
        if (ret != '0) own[ret_line] <= own_n;
        wait_ <= fix_n;
        if (fix_n) begin fix64 <= fix64_n; fix_d <= fix_dn; end
        if (wait_) run <= 1'b1;
        for (int p = 0; p < 3; p++) if (run && res[p].v && res[p].own) begin
            run <= 1'b0;
            f   <= f | res[p].s.f;
            cc[1] <= res[p].s.c1;
        end
        if (!rst_n) begin
            // ASSUMPTION A129: RESET leaves the unit as on the K6: control word 0040h, all registers zero
            top <= '{top: 3'd0, emp: '0}; cw <= '0; f <= '0; cc <= '0; wait_ <= 1'b0; run <= 1'b0;
            for (int i = 0; i < 16; i++) map[i] <= '{ind: 1'b0, p: 7'(3 * LINES + i)};
            for (int l = 0; l < LINES; l++) for (int k = 0; k < 3; k++) own[l][k] <= 7'(3 * l + k);
        end
    end

`ifdef FORMAL
    // No register has two owners and none is lost: of the 3 * LINES places and the 16 registers of the map, one names it
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    preg_t      f_r;
    logic [4:0] f_at, f_go;                     // who owns it: a place, or 3 * LINES and more: the map
    function automatic logic [4:0] f_swap(logic [4:0] at, x, y);
        return at == x ? y : at == y ? x : at;
    endfunction
    logic [3:0][4:0] f_s;                       // after none, one, two and three places
    always_comb begin
        f_s[0] = f_at;
        for (int k = 0; k < 3; k++) begin
            f_s[k + 1] = f_s[k];
            if (ret[k] && ops[ret_line][k].v && !st[ret_line][k].drop) begin
                if (ops[ret_line][k].fop == F_XCH) f_s[k + 1] = f_swap(f_s[k], 5'(3 * LINES) + 5'(f_step[k].a), 5'(3 * LINES) + 5'(f_step[k].b));
                else if (ops[ret_line][k].dv) f_s[k + 1] = f_swap(f_s[k], 5'(3 * ret_line) + 5'(k), 5'(3 * LINES) + 5'(f_step[k].d));
            end
        end
        f_go = f_s[3];
        assume (ret_line < 5'(LINES) && f_any < 7'(FREGS));
    end
    always_ff @(posedge clk) begin
        f_at <= f_go;
        if (!rst_n) begin
            f_r <= f_any;
            f_at <= 5'(f_any);                  // as after reset: register n belongs to place n
        end
    end
    // f_at tells for each place and each name in the map whether it has the register f_r
    function automatic logic f_owned(fname_t [15:0] m, preg_t [LINES-1:0][2:0] w, logic [4:0] at, preg_t r);
        f_owned = at < 5'(FREGS);
        for (int l = 0; l < LINES; l++) for (int k = 0; k < 3; k++) f_owned = f_owned && (w[l][k] == r) == (at == 5'(3 * l + k));
        for (int i = 0; i < 16; i++) f_owned = f_owned && (m[i].p == r) == (at == 5'(3 * LINES + i));
    endfunction
    function automatic preg_t [LINES-1:0][2:0] f_with(preg_t [LINES-1:0][2:0] w, logic [4:0] l, preg_t [2:0] n);
        f_with = w;
        f_with[l] = n;
    endfunction
`ifdef F_PART
    // One clock from any state in which the rule holds; a part for each place that retires, which takes the part before for granted
    always_comb begin
        assume (f_r < 7'(FREGS) && f_owned(map_s[`F_PART], f_with(own, ret_line, own_s[`F_PART]), f_s[`F_PART], f_r));
        assert (f_owned(map_s[`F_PART + 1], f_with(own, ret_line, own_s[`F_PART + 1]), f_s[`F_PART + 1], f_r));
        // Nothing changes without a retirement
        if (ret == '0) assert (map_n == map && top_n == top && own_n == own[ret_line]);
    end
`else
    always_comb if (past) assert (f_owned(map, own, f_at, f_r));        // after reset
`endif
    (* keep *) logic cov;                       // three results for the same register in one clock
    assign cov = past && ret == '1 && ops[ret_line][0].dv && ops[ret_line][1].dv && ops[ret_line][2].dv && own_n[1] == own[ret_line][0] && own_n[2] == own[ret_line][1];
`endif
endmodule
