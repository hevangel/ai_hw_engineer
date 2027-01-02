// Instruction fetch: next address, instruction cache, buffer of 16-byte
// chunks and the length decoder, which separates three instructions per
// clock (OPT 2.2, FOG 6.2 and 6.3).
//
//   BTB0        address to the branch predictor
//   BTB1, IFU0  its answer, and the physical address; a predicted jump costs one lost clock
//   IFU1        16 bytes from the cache, into the buffer
//   IFU2        instruction boundaries
//   ID0         fields, into the instruction buffer of p6_front
//
// A stage that cannot go on holds the ones before it.
// ASSUMPTION P14: the buffer holds the two chunks of the P6 and one more.
// Instruction blocks always start at an instruction.
module p6_fetch
    import p6_pkg::*;
#(parameter bit BP = 1) (
    input  logic          clk, rst_n,
    input  logic          d32,
    // New start: from the decoders or from the core
    input  logic          go,
    input  logic [31:0]   go_la,
    input  logic          stop,                  // no fetching until the next start
    // Predictor
    output logic          bp_req, bp_use,
    output logic [31:0]   bp_la,
    input  logic          bp_hit,
    input  logic [3:0]    bp_off,
    input  logic [31:0]   bp_tgt,
    input  logic [15:0]   bp_known,
    input  rsp_t          bp_rsp, bp_rsp_b,
    // Translation, in IFU0
    output logic          t_v,
    output logic [31:0]   t_la,
    input  logic          t_hit, t_fault,
    input  logic [4:3]    t_attr,
    output logic [4:3]    ic_attr,
    input  logic [35:12]  t_pa,
    // Instruction cache, in IFU1
    output logic          ic_v, ic_accept,
    output logic [35:4]   ic_pa,
    input  logic          ic_hit,
    input  logic [127:0]  ic_d,
    // Instructions
    output insn_t [2:0]   x,
    output logic [1:0]    x_n,
    input  logic [1:0]    x_room,                // places in the instruction buffer, 3 for more
    output logic          empty                  // no instruction on its way to ID0
);
    typedef struct packed {
        logic [127:0] d;
        logic [31:4]  la;
        logic [3:0]   first, last;
        logic         term;                      // a jump is predicted after `last`
        logic [31:0]  tgt;
        logic [15:0]  known;
        rsp_t         rsp, rsp_b;
        logic         pf;
    } chunk_t;
    chunk_t c [3], in, m2, ch;
    logic [1:0] cn;
    logic [31:0] pc, la1;
    logic run, v1, v2, go2, go3;                 // a stage is filled; it hands over in this clock
    logic [35:12] pa2;
    logic [1:0] np;                              // chunks for which the prediction is ignored

    logic fix; logic [31:0] fix_la;              // the predicted jump is not at the end of an instruction
    logic jump1;
    // IFU1
    assign ic_accept = cn < 3 && !stop && !go;
    assign ic_v = v2 && !m2.pf; assign ic_pa = {pa2, m2.la[11:4]};
    assign go3 = v2 && (m2.pf || ic_hit) && cn < 3;
    always_comb begin ch = m2; ch.d = ic_d; end
    // BTB1, IFU0
    assign t_v = v1; assign t_la = la1;
    assign go2 = v1 && t_hit && (!v2 || go3);
    assign jump1 = go2 && BP && bp_hit && np == 0 && !t_fault;
    assign bp_use = go2 && np == 0 && !t_fault && !go && !fix;
    // BTB0. While the next stage waits, the predictor answers for the same address again
    logic go1;
    assign go1 = run && !go && (!v1 || go2);
    assign bp_req = go1 || v1;
    assign bp_la = v1 && !go2 ? la1 : pc;
    always_comb begin
        in.d = '0; in.la = la1[31:4]; in.first = la1[3:0]; in.last = jump1 ? bp_off : 4'd15; in.term = jump1; in.tgt = bp_tgt;
        in.known = BP && np == 0 ? bp_known : 16'b0; in.rsp = bp_rsp; in.rsp_b = bp_rsp_b; in.pf = t_fault;
    end

    // ------------------------------------------------------------------
    // IFU2: a packet of 16 bytes that starts at the next instruction. The
    // length of an instruction is found at each of its bytes, and then the
    // real starts are linked. Instructions wholly in the packet go on. From
    // one with several prefixes a prefix is taken off per clock, up to the
    // last (FOG 6.3, prefixes).
    logic [3:0]  off, o0;
    logic        fresh;                          // the next instruction starts at c[0].first
    pfx_t        pfx, pfx_n;
    logic [31:0] pla;                            // start of the instruction that lost prefixes
    logic [15:0][7:0] pk; logic [15:0] pknown, second;   // bytes; branches known at them; they lie in c[1]
    logic [19:0][7:0] pkx;
    logic [4:0]  va, tpos;                       // valid bytes; end of a predicted jump
    logic        term;
    len_t [15:0] at;
    logic [2:0][4:0] st;                         // start of the three instructions, and end of each
    logic [2:0][4:0] en;
    len_t [2:0]  il;
    logic [2:0]  fit;
    assign o0 = fresh ? c[0].first : off;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [255:0] w, wr; logic [31:0] kr, sr;
    /* verilator lint_on UNUSEDSIGNAL */
    assign w = {c[1].d, c[0].d};
    assign wr = w >> {o0, 3'b0};
    assign kr = {c[1].known, c[0].known} >> o0;
    assign sr = 32'hffff0000 >> o0;
    assign pk = wr[127:0]; assign pknown = kr[15:0]; assign second = sr[15:0];
    assign pkx = {32'b0, pk};                    // an instruction that needs more bytes does not fit anyway
    always_comb begin
        logic [5:0] t;
        term = c[0].term || (cn > 1 && c[1].term);
        t = 6'({!c[0].term, c[0].term ? c[0].last : c[1].last}) + 6'd1 - 6'(o0);
        tpos = t > 16 ? 5'd31 : t[4:0];
        if (cn == 0 || c[0].pf) va = 0;
        else if (term) va = t > 16 ? 5'd16 : t[4:0];
        else if (cn == 1 || c[1].pf) va = 5'd16 - 5'(o0);
        else va = 16;
    end
    generate for (genvar g = 0; g < 16; g++) begin : g_len
        p6_len u_len (.b(pkx[g +: 5]), .d32, .os_i(g == 0 && pfx.n != 0 ? pfx.os : d32), .as_i(g == 0 && pfx.n != 0 ? pfx.as : d32), .x(at[g]));
    end endgenerate
    assign st[0] = 0; assign il[0] = at[0];
    assign en[0] = 5'(il[0].len);
    assign st[1] = en[0]; assign il[1] = at[st[1][3:0]];
    assign en[1] = st[1] + 5'(il[1].len);
    assign st[2] = en[1]; assign il[2] = at[st[2][3:0]];
    assign en[2] = st[2] + 5'(il[2].len);
    logic one;                                   // only the last allowed prefix: too long, goes on as it is
    assign one = pfx.n == 14;
    assign fit[0] = en[0] <= va && va != 0 && (!il[0].more || one);
    assign fit[1] = fit[0] && en[1] <= va && !il[1].more;    // en[0] < va, since every length is at least 1
    assign fit[2] = fit[1] && en[2] <= va && !il[2].more;

    // The instructions of a packet between IFU2 and ID0
    typedef struct packed {
        logic [15:0][7:0]    pk;
        logic [31:0]         la0, la;            // of the first instruction, of the packet
        logic [2:0][4:0]     st, en;
        len_t [2:0]          il;
        pfx_t                pfx;
        logic                pf;
        logic [2:0]          known, hit;
        logic [31:0]         tgt;
        rsp_t [2:0]          rsp;
    } grp_t;
    grp_t ld, ldn; logic [1:0] ld_n, ldn_n;
    logic ld_go, strip;
    logic [1:0] drop; logic [3:0] off_n; logic fresh_n;
    assign ld_go = ld_n <= x_room;               // ID0 is free
    always_comb begin
        logic [5:0] e;
        logic [2:0] h;
        ldn.pk = pk; ldn.la = {c[0].la, o0}; ldn.la0 = pfx.n != 0 ? pla : ldn.la;
        ldn.st = st; ldn.en = en; ldn.il = il; ldn.pfx = pfx;
        if (pfx.n == 0) begin ldn.pfx = '0; end
        ldn.pf = 0; ldn.tgt = c[0].term ? c[0].tgt : c[1].tgt;
        for (int i = 0; i < 3; i++) begin
            h[i] = term && en[i] == tpos;
            ldn.known[i] = pknown[4'(en[i] - 5'd1)];
            ldn.hit[i] = h[i];
            ldn.rsp[i] = h[i] ? (c[0].term ? c[0].rsp : c[1].rsp) : second[4'(en[i] - 5'd1)] ? c[1].rsp_b : c[0].rsp_b;
        end
        ldn_n = fit[2] ? 2'd3 : fit[1] ? 2'd2 : {1'b0, fit[0]};
        e = 6'(o0) + {1'b0, fit[2] ? en[2] : fit[1] ? en[1] : fit[0] ? en[0] : 5'd0};
        strip = !fit[0] && il[0].more && va >= 2;
        if (strip) e = 6'(o0) + 6'd1;
        off_n = e[3:0]; drop = e[5:4]; fresh_n = fresh && !fit[0] && !strip;
        if (fresh && !fit[0] && !strip) off_n = off;
        if ((fit[0] && h[0]) || (fit[1] && h[1]) || (fit[2] && h[2])) begin drop = c[0].term ? 2'd1 : 2'd2; fresh_n = 1; end
        pfx_n = strip ? pfx : '0;
        if (strip) begin
            if (pfx.n == 0) begin pfx_n = '0; pfx_n.os = d32; pfx_n.as = d32; end
            pfx_n.n = pfx.n + 4'd1;
            case (pk[0])
                8'h26: begin pfx_n.seg = 0; pfx_n.segv = 1; end
                8'h2e: begin pfx_n.seg = 1; pfx_n.segv = 1; end
                8'h36: begin pfx_n.seg = 2; pfx_n.segv = 1; end
                8'h3e: begin pfx_n.seg = 3; pfx_n.segv = 1; end
                8'h64: begin pfx_n.seg = 4; pfx_n.segv = 1; end
                8'h65: begin pfx_n.seg = 5; pfx_n.segv = 1; end
                8'h66: pfx_n.os = !d32;
                8'h67: pfx_n.as = !d32;
                8'hf0: pfx_n.lock = 1;
                8'hf2: pfx_n.rep = 2;
                default: pfx_n.rep = 3;
            endcase
        end else if (!fit[0]) pfx_n = pfx;
        // The first instruction does not fit
        fix = 0; fix_la = ldn.la0;
        if (!fit[0] && !strip && cn != 0) begin
            if (c[0].pf || (cn > 1 && !c[0].term && c[1].pf)) begin   // it needs a page that is not there
                ldn.pf = 1; ldn_n = 1; ldn.hit[0] = 0;
            end else if (term && ld_go) fix = 1;                      // the jump would end inside of it
        end
        if (!ld_go) begin drop = 0; off_n = off; fresh_n = fresh; pfx_n = pfx; end
    end

    // ID0
    generate for (genvar g = 0; g < 3; g++) begin : g_dec
        insn_t f;
        p6_predec u_dec (.b(120'({8'b0, ld.pk} >> {ld.st[g][3:0], 3'b0})), .i(ld.il[g]), .pf(g == 0 ? ld.pfx : '0),
            .la(g == 0 ? ld.la0 : ld.la + 32'(ld.st[g])), .nla(ld.la + 32'(ld.en[g])), .x(f));
        always_comb begin
            x[g] = f; x[g].pf = ld.pf && g == 0; x[g].known = ld.known[g]; x[g].hit = ld.hit[g]; x[g].tgt = ld.tgt; x[g].rsp = ld.rsp[g];
        end
    end endgenerate
    assign x_n = ld_go ? ld_n : 2'd0;
    assign empty = ld_n == 0 && ldn_n == 0;

    always_ff @(posedge clk) begin
        logic [1:0] n;
        n = cn - drop;
        for (int i = 0; i < 3; i++) if (i + 32'(drop) < 3) c[i] <= c[2'(i) + drop];
        off <= off_n; fresh <= fresh_n; pfx <= pfx_n;
        if (ld_go && strip && pfx.n == 0) pla <= {c[0].la, o0};
        if (ld_go) begin ld <= ldn; ld_n <= ldn_n; end
        if (go3) begin c[n] <= ch; n = n + 2'd1; v2 <= 0; end
        cn <= n;
        if (go2) begin
            v1 <= 0; v2 <= 1; m2 <= in; pa2 <= t_pa; ic_attr <= t_attr;
            if (np != 0) np <= np - 2'd1;
        end
        if (go1) begin v1 <= 1; la1 <= pc; pc <= {pc[31:4] + 28'd1, 4'b0}; end
        if (jump1) begin pc <= bp_tgt; v1 <= 0; end
        if (go2 && t_fault) begin run <= 0; v1 <= 0; end
        if (fix) begin pc <= fix_la; np <= 2; run <= 1; end
        if (go) begin pc <= go_la; np <= 0; run <= 1; end
        if (fix || go) begin v1 <= 0; v2 <= 0; cn <= 0; fresh <= 1; pfx <= '0; end
        if (stop) begin run <= 0; v1 <= 0; v2 <= 0; cn <= 0; end
        if (go || stop) ld_n <= 0;
        if (!rst_n) begin run <= 0; v1 <= 0; v2 <= 0; cn <= 0; ld_n <= 0; fresh <= 1; np <= 0; pfx <= '0; end
    end
endmodule
