// Predecode logic between the bus and the instruction cache: eight units, one
// for each byte of a quadword, each looking at up to three bytes.
//
// OPT ch. 5 ("The processor predecode scheme"): an instruction gets no predecode
// information if its length cannot be told from three bytes, if it is longer
// than seven bytes, if it is not short decodable, or if the bytes needed lie in
// the next cache line. The length holds for 32-bit code; ddep says when it is
// different in 16-bit code.
module k6_predecode
    import k6_pkg::*;
#(
    parameter bit M8 = 1'b0         // Model 8, the K6-2
) (
    input  logic [7:0][7:0] b,      // the quadword
    input  logic [1:0][7:0] next,   // the first two bytes of the following one
    input  logic            last,   // last quadword of the line: `next` is unknown
    output pre_t [7:0]      pre
);
    logic [9:0][7:0] w;
    assign w = {next, b};

    for (genvar i = 0; i < 8; i++) begin : unit
        logic       f, mrm, sib, seen;
        logic [7:0] op, m;
        logic [3:0] len32, len16;
        always_comb begin
            f   = w[i] == 8'h0f;
            op  = f ? w[i+1] : w[i];
            m   = f ? w[i+2] : w[i+1];
            mrm = has_modrm(f, op, M8);
            sib = mrm && m[7:6] == 2'b00 && m[2:0] == 3'd4;
            // The bytes that were looked at exist, and [ESI] cannot be told
            // from a 16-bit direct address
            seen = !(sib && f) && !(mrm && m[7:6] == 2'b00 && m[2:0] == 3'd6);
            if (last && i + 32'(f) + 32'(mrm) + 32'(sib) > 7) seen = 1'b0;
            len32 = 4'd1 + 4'(f) + (mrm ? 4'(modrm_len(m, w[i+2][2:0], 1'b1)) : 4'd0)
                + 4'(imm_len(f, op, m[5:3], 1'b1, 1'b1, M8));
            len16 = 4'd1 + 4'(f) + (mrm ? 4'(modrm_len(m, w[i+2][2:0], 1'b0)) : 4'd0)
                + 4'(imm_len(f, op, m[5:3], 1'b0, 1'b0, M8));
            pre[i] = '0;
            if (seen && len32 < 4'd8 && op_class(f, op, m, M8) == SHORT)
                pre[i] = '{len32[2:0], len32 != len16, mrm};
        end
    end
endmodule
