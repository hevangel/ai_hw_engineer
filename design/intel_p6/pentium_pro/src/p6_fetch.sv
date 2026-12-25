// Instruction fetch: next address, instruction cache, buffer of 16-byte
// chunks and the length decoder, which separates three instructions per
// clock (OPT 2.2, FOG 6.2 and 6.3).
//
//   F0  address to the branch predictor and the cache
//   F1  answer of both; a predicted jump costs one lost clock
//   LD  instruction boundaries, into the instruction buffer
//
// ASSUMPTION P14: the buffer holds the two chunks of the P6 and the one that
// arrives. Instruction blocks always start at an instruction.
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
    input  logic [1:0]    bp_rsp, bp_rsp_b,
    // Translation, same clock
    output logic          t_v,
    output logic [31:0]   t_la,
    input  logic          t_hit, t_fault,
    input  logic [35:12]  t_pa,
    // Instruction cache
    output logic          ic_v,
    output logic [35:4]   ic_pa,
    input  logic          ic_hit,
    input  logic [127:0]  ic_d,
    // Instructions
    output insn_t [2:0]   x,
    output logic [1:0]    x_n,
    input  logic [1:0]    x_room                 // places in the instruction buffer, 3 for more
);
    typedef struct packed {
        logic [127:0] d;
        logic [31:4]  la;
        logic [3:0]   first, last;
        logic         term;                      // a jump is predicted after `last`
        logic [31:0]  tgt;
        logic [15:0]  known;
        logic [1:0]   rsp, rsp_b;
        logic         pf;
    } chunk_t;
    chunk_t c [3], in;
    logic [1:0] cn;
    logic [31:0] pc, la1;
    logic run, v1;
    logic [1:0] np;                              // chunks for which the prediction is ignored

    logic fix; logic [31:0] fix_la;              // the predicted jump is not at the end of an instruction
    logic ok1, jump1;
    assign t_v = v1; assign t_la = la1;
    assign ic_v = v1 && t_hit && !t_fault; assign ic_pa = {t_pa, la1[11:4]};
    assign ok1 = v1 && t_hit && (t_fault || ic_hit);
    assign jump1 = ok1 && BP && bp_hit && np == 0 && !t_fault;
    assign bp_use = ok1 && np == 0 && !t_fault && !go && !fix;
    assign bp_req = run && !go && 3'(cn) + 3'(v1) < 3;
    assign bp_la = pc;
    always_comb begin
        in.d = ic_d; in.la = la1[31:4]; in.first = la1[3:0]; in.last = jump1 ? bp_off : 4'd15; in.term = jump1; in.tgt = bp_tgt;
        in.known = BP && np == 0 ? bp_known : 16'b0; in.rsp = bp_rsp; in.rsp_b = bp_rsp_b; in.pf = t_fault;
    end

    // Length decoder
    logic [3:0]  off;
    logic        fresh;                          // the next instruction starts at c[0].first
    logic [255:0] w;
    logic [5:0]  avail;
    logic [2:0][5:0] at;                         // position of an instruction in w
    logic [2:0][4:0] ln;
    insn_t [2:0] p;
    logic [3:0]  o0;
    assign o0 = fresh ? c[0].first : off;
    generate for (genvar g = 0; g < 3; g++) begin : g_ld
        logic [119:0] b;
        assign b = 120'(w >> {at[g][4:0], 3'b0});
        p6_predec u_ld (.b(b), .d32(d32), .x(p[g]), .len(ln[g]));
    end endgenerate
    assign at[0] = {2'b0, o0};
    assign at[1] = at[0] + 6'(ln[0]);
    assign at[2] = at[1] + 6'(ln[1]);
    logic [1:0] drop; logic [3:0] off_n; logic fresh_n;
    always_comb begin
        logic halt;
        logic [5:0] e;
        logic [4:0] li;
        /* verilator lint_off UNUSEDSIGNAL */
        chunk_t k;
        /* verilator lint_on UNUSEDSIGNAL */
        w = {cn > 1 && !c[0].term ? c[1].d : 128'b0, c[0].d};
        avail = cn == 0 ? 6'd0 : c[0].term ? 6'(c[0].last) + 6'd1 : cn == 1 ? 6'd16 : c[1].term ? 6'(c[1].last) + 6'd17 : 6'd32;
        x = p; x_n = 0; halt = 0; fix = 0; fix_la = 0; drop = 0; off_n = o0; fresh_n = fresh; e = 0; li = 0; k = c[0];
        for (int i = 0; i < 3; i++) begin
            e = at[i] + 6'(ln[i]); li = 5'(e - 6'd1);
            k = li[4] ? c[1] : c[0];
            x[i].la = {c[0].la, 4'b0} + 32'(at[i]);
            x[i].nla = x[i].la + 32'(ln[i]);
            x[i].hit = k.term && li[3:0] == k.last;
            x[i].known = k.known[li[3:0]]; x[i].tgt = k.tgt; x[i].rsp = x[i].hit ? k.rsp : k.rsp_b;
            x[i].pf = 0;
            if (cn == 0 || i >= 32'(x_room)) halt = 1;
            if (!halt && (c[0].pf || (cn > 1 && !c[0].term && c[1].pf && e > 16))) begin
                // The fault belongs to the instruction that needs the page
                x[i].pf = 1; x[i].hit = 0; x_n = 2'(i + 1); halt = 1;
            end
            if (!halt && e > avail) begin
                halt = 1;
                if (c[0].term || (cn > 1 && c[1].term)) begin fix = 1; fix_la = x[i].la; end
            end
            if (!halt) begin
                x_n = 2'(i + 1);
                off_n = e[3:0]; fresh_n = 0; drop = e[5:4];
                if (x[i].hit) begin drop = li[4] ? 2'd2 : 2'd1; fresh_n = 1; halt = 1; end
            end
        end
    end

    always_ff @(posedge clk) begin
        logic [1:0] n;
        n = cn - drop;
        for (int i = 0; i < 3; i++) if (i + 32'(drop) < 3) c[i] <= c[2'(i) + drop];
        off <= off_n; fresh <= fresh_n;
        v1 <= bp_req; la1 <= pc;
        if (bp_req) pc <= {pc[31:4] + 28'd1, 4'b0};
        if (v1 && ok1) begin
            c[n] <= in; n = n + 2'd1;
            if (np != 0) np <= np - 2'd1;
            if (jump1) begin pc <= bp_tgt; v1 <= 0; end
        end else if (v1) begin pc <= la1; v1 <= 0; end   // again when the line has arrived
        if (v1 && t_hit && t_fault) begin run <= 0; v1 <= 0; end
        cn <= n;
        if (fix) begin pc <= fix_la; np <= 2; run <= 1; end
        if (go) begin pc <= go_la; np <= 0; run <= 1; end
        if (fix || go) begin v1 <= 0; cn <= 0; fresh <= 1; end
        if (stop) begin run <= 0; v1 <= 0; cn <= 0; end
        if (!rst_n) begin run <= 0; v1 <= 0; cn <= 0; fresh <= 1; np <= 0; end
    end
endmodule
