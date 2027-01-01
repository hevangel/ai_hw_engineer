// Predecode logic: goes through the instructions in up to eight bytes per clock while a line is filled.
//
// Specification 7.1. The state holds what is known of the instruction in progress, so quadwords and lines may end
// anywhere. `start` begins a new instruction at byte `pos`; the bytes before it get no bits.
// ASSUMPTION A12: the functional bit of the bytes before the last one marks prefixes, on both paths.
module k7_predecode
    import k7_pkg::*;
(
    input  logic            clk, rst_n,
    input  logic            en, start,
    input  logic [2:0]      pos,
    input  logic            d32,            // CS.D
    input  logic [7:0][7:0] b,
    output logic [7:0]      s, e, f,
    output bkind_t [7:0]    kind,
    output logic            mid             // the last instruction goes on behind these bytes
);
    typedef enum logic [2:0] {S_FIRST, S_TWO, S_MODRM, S_SIB, S_TAIL} st_t;
    typedef struct packed {
        st_t         st;
        logic [3:0]  n;                     // bytes so far
        logic        osz, asz;              // opposite size
        logic        two;
        logic [7:0]  op;
        logic [3:0]  tail;                  // bytes still to come
        logic        vec, disp0;            // disp0: a base of 5 adds a displacement
        bkind_t      kind;
    } state_t;

    localparam state_t FRESH = '{st: S_FIRST, kind: B_NONE, default: '0};
    state_t q, c;

    always_comb begin
        logic       opcode, last, a32;
        logic [7:0] m;
        s = '0; e = '0; f = '0;
        for (int i = 0; i < 8; i++) kind[i] = B_NONE;
        c = start ? FRESH : q;
        for (int i = 0; i < 8; i++) begin
            opcode = 1'b0; last = 1'b0; m = 8'd0; a32 = d32 ^ c.asz;
            if (!start || i >= 32'(pos)) begin
                s[i] = c.n == 4'd0;
                c.n  = c.n + 4'd1;
                unique case (c.st)
                    S_FIRST:
                        if (is_prefix(b[i])) begin
                            f[i] = 1'b1;
                            if (b[i] == 8'h66) c.osz = 1'b1;
                            if (b[i] == 8'h67) c.asz = 1'b1;
                        end else if (b[i] == 8'h0f) c.st = S_TWO;
                        else begin c.op = b[i]; opcode = 1'b1; end
                    S_TWO: begin c.op = b[i]; c.two = 1'b1; opcode = 1'b1; end
                    S_MODRM: m = operand(c.two, c.op, b[i]);
                    S_SIB: begin
                        if (c.disp0 && b[i][2:0] == 3'd5) c.tail = c.tail + 4'd4;
                        c.st = S_TAIL;
                        last = c.tail == 4'd0;
                    end
                    default: begin c.tail = c.tail - 4'd1; last = c.tail == 4'd0; end
                endcase
                if (opcode && has_modrm(c.two, c.op)) c.st = S_MODRM;
                else if (opcode || c.st == S_MODRM) begin
                    // Everything but the length of a displacement after SIB is known now
                    c.vec  = path(c.two, c.op, m, d32 ^ c.osz) == 2'b01;
                    c.kind = branch_kind(c.two, c.op, m);
                    c.tail = 4'(imm_len(c.two, c.op, m[5:3], d32 ^ c.osz, a32));
                    c.disp0 = 1'b0;
                    c.st   = S_TAIL;
                    if (!opcode) begin
                        c.tail = c.tail + 4'(disp_len(m, 3'd0, a32));
                        if (has_sib(m, a32)) begin c.st = S_SIB; c.disp0 = m[7:6] == 2'b00; end
                    end
                    last = c.st == S_TAIL && c.tail == 4'd0;
                end
                if (last) begin e[i] = 1'b1; f[i] = c.vec; kind[i] = c.kind; c = FRESH; end
                else if (c.n == 4'd15) begin e[i] = 1'b1; f[i] = 1'b0; c = FRESH; end     // too long
            end
        end
    end

    assign mid = c.n != 4'd0;

    always_ff @(posedge clk)
        if (!rst_n) q <= FRESH;
        else if (en) q <= c;
endmodule
