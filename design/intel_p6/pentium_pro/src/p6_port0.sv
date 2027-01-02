// Port 0: ALU, shifter, LEA, multiplier and divider.
//
// Results of one, four and more clocks share one result bus. A micro-op
// takes the bus at a fixed distance; if that place is taken already it waits
// in the first stage and the port accepts nothing in that clock.
module p6_port0
    import p6_pkg::*;
#(parameter int ROB_N = 40) (
    input  logic clk, rst_n,
    output logic ready,
    input  iss_t iss,
    output wb_t  wb,
    input  tag_t head,
    input  logic restart, clear,
    input  tag_t restart_tag,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [15:0] fcw                      // rounding and precision
    /* verilator lint_on UNUSEDSIGNAL */
);
    localparam int ML = 4;                       // multiply
    function automatic logic [6:0] age(input tag_t t);
        return t >= head ? {1'b0, t} - {1'b0, head} : {1'b0, t} + 7'(ROB_N) - {1'b0, head};
    endfunction
    function automatic logic dead(input tag_t t);
        return clear || (restart && age(t) > age(restart_tag));
    endfunction

    iss_t e;                                     // first stage
    logic [DW-1:0] ad; logic [5:0] af;
    p6_alu u_alu (.op(e.u.op), .sz(e.u.d.sz), .a(e.a), .b(e.b), .f(e.f), .imm(e.u.imm), .d(ad), .fo(af));

    logic dbusy, ddone, dtake, dflt; logic [63:0] dq; tag_t dtag; logic [1:0] dsz;
    logic mul, div, go, fp;
    assign fp = e.u.op[6:5] == 2'b11;
    // Multiplier: operands extended to 33 bits, three registers
    typedef struct packed {logic v; tag_t tag; logic [1:0] sz; logic s; logic [63:0] p;} mul_t;
    mul_t m [1:ML-1];
    // x87. The multipliers and dividers of integers and the x87 unit are not in
    // use at the same time, so their results never meet on the bus
    logic [4:0] fop;
    logic [79:0] fa, fb, fd;
    logic [63:0] comi;                           // by tag: the result goes to EFLAGS
    logic fready, fdone, fbusy, fsf, fc1, mbusy;
    logic [5:0] ftag, fexc; logic [2:0] fcc;
    logic [63:0] killed;
    always_comb begin
        fop = e.u.op[4:0]; fb = e.b;
        fa = e.u.bimm && fop == FX_LD32 ? {48'b0, e.u.imm} : e.a;
        // ASSUMPTION P25: FCMOVcc takes three operands in one micro-op
        if (fop == FX_CMOV) begin fa = cond(e.u.imm[3:0], e.f) ? e.b : e.a; fop = FX_ST80; end
        if (fop == FX_JOIN) begin fa = {e.b[15:0], e.a[63:0]}; fop = FX_LD80; end
        if (fop == FX_HIGH) begin fa = {64'b0, e.a[79:64]}; fop = FX_ST80; end
        if (fop == FX_ILD) fa = {16'b0, {32{e.a[31]}}, e.a[31:0]};
        if (fop == FX_ILD64) fop = FX_ILD;
        for (int t = 0; t < 64; t++) killed[t] = dead(tag_t'(t));
    end
    assign mbusy = m[1].v || m[2].v || m[3].v;
    p6_fpx u_fpx (.clk, .rst_n, .v(e.v && fp && !mbusy && !dbusy && !dead(e.tag)), .op(fop), .a(fa), .b(fb),
        .ea(e.u.fpe[0]), .eb(e.u.fpe[1]), .full(e.u.fpe[2]), .range_mask(fcw[4:3]), .pc(fcw[9:8]), .rc(fcw[11:10]), .tag(e.tag), .ready(fready),
        .done(fdone), .done_tag(ftag), .d(fd), .exc(fexc), .sf(fsf), .c1(fc1), .cc(fcc), .killed, .busy(fbusy));
    logic [1:0] ms;                              // size of the factors
    assign mul = e.u.op inside {X_MUL, X_IMUL, X_MUL8, X_IMUL8};
    assign ms = e.u.op == X_MUL8 || e.u.op == X_IMUL8 ? 2'd0 : e.u.d.sz;
    assign div = e.u.op == X_DIV || e.u.op == X_IDIV;

    logic [32:0] ma, mb;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [65:0] mp;                             // bits 65-64 repeat the sign
    /* verilator lint_on UNUSEDSIGNAL */
    always_comb begin
        logic s;
        s = e.u.op == X_IMUL || e.u.op == X_IMUL8;
        case (ms)
            0: begin ma = {{25{s & e.a[7]}}, e.a[7:0]}; mb = {{25{s & e.b[7]}}, e.b[7:0]}; end
            1: begin ma = {{17{s & e.a[15]}}, e.a[15:0]}; mb = {{17{s & e.b[15]}}, e.b[15:0]}; end
            default: begin ma = {s & e.a[31], e.a[31:0]}; mb = {s & e.b[31], e.b[31:0]}; end
        endcase
        mp = $signed(ma) * $signed(mb);
    end

    p6_div u_div (.clk, .rst_n, .go(go && div && !dead(e.tag)), .sgn(e.u.op == X_IDIV), .kill(dbusy && dead(dtag)), .sz(e.u.d.sz),
        .a(e.a[63:0]), .b(e.b[31:0]), .busy(dbusy), .done(ddone), .take(dtake), .q(dq), .fault(dflt));

    // The bus in this clock: multiplier, then divider, then ALU
    always_comb begin
        logic [63:0] p; logic wide;
        wb = '0; dtake = 0; go = 0; p = m[ML-1].p; wide = 0;
        if (fdone) begin
            wb.v = 1; wb.tag = ftag; wb.d = fd; wb.fx = {fexc, fsf, fc1, fcc};
            // ZF, PF, CF from C3, C2, C0; the others are cleared, as the processor does
            if (comi[ftag]) wb.f = {2'b0, fcc[2], 1'b0, fcc[1], fcc[0]};
        end else if (m[ML-1].v) begin
            wb.v = 1; wb.tag = m[ML-1].tag;
            // The product does not fit the size of the operands
            case (m[ML-1].sz)
                0: begin wide = p[15:8] != (m[ML-1].s ? {8{p[7]}} : 8'b0); wb.d = DW'(p[15:0]); end
                1: begin wide = p[31:16] != (m[ML-1].s ? {16{p[15]}} : 16'b0); wb.d = DW'(p[31:0]); end
                default: begin wide = p[63:32] != (m[ML-1].s ? {32{p[31]}} : 32'b0); wb.d = DW'(p); end
            endcase
            // ASSUMPTION P12: the undefined flags are SF of the lower half, PF, and zero
            wb.f = {wide, m[ML-1].sz == 0 ? p[7] : m[ML-1].sz == 1 ? p[15] : p[31], 2'b0, ~^p[7:0], wide};
        end else if (ddone) begin
            dtake = 1; wb.v = 1; wb.tag = dtag; wb.fault = dflt;
            wb.d = dsz == 0 ? DW'(dq[15:0]) : dsz == 1 ? DW'(dq[31:0]) : DW'(dq);
        end else if (e.v && !mul && !div && !fp) begin
            go = 1; wb.v = 1; wb.tag = e.tag; wb.d = ad; wb.f = af;
        end
        if (e.v && mul) go = !fbusy;
        if (e.v && div) go = !dbusy && !fbusy;
        if (e.v && fp) go = fready && !mbusy && !dbusy;
    end
    assign ready = !e.v || go;

    always_ff @(posedge clk) begin
        if (ready) e <= iss;
        else if (dead(e.tag)) e.v <= 0;
        // The reservation station sends nothing that is cancelled in this clock
        m[1] <= '{v: go && mul && !dead(e.tag), tag: e.tag, sz: ms, s: e.u.op == X_IMUL || e.u.op == X_IMUL8, p: mp[63:0]};
        for (int i = 2; i < ML; i++) begin m[i] <= m[i-1]; if (dead(m[i-1].tag)) m[i].v <= 0; end
        if (go && div) begin dtag <= e.tag; dsz <= e.u.d.sz; end
        if (go && fp) comi[e.tag] <= e.u.op[4:0] == FX_COMI || e.u.op[4:0] == FX_UCOMI;
        if (!rst_n) begin e.v <= 0; for (int i = 1; i < ML; i++) m[i].v <= 0; end
    end
endmodule
