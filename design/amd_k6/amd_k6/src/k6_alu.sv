// The operations that both register units execute.
module k6_alu
    import k6_pkg::*;
(
    input  logic [5:0]  typ,
    input  logic [3:0]  ext,
    input  logic [1:0]  dsz,
    input  logic [31:0] a, b,           // aligned to bit 0; b of R_SEXT and R_ZEXT not
    input  logic        cf,
    output logic [31:0] res,            // aligned to bit 0
    output stat_t       st
);
    logic        sub, carry;
    logic [31:0] y;
    logic [32:0] sum;
    logic [31:0] cv;                    // carries into each bit
    assign sub   = typ[5:1] inside {5'h03, 5'h05, 5'h07};
    assign carry = typ[5:1] inside {5'h02, 5'h03} && cf;
    assign y     = sub ? ~b : b;
    assign sum   = {1'b0, a} + {1'b0, y} + 33'(sub ^ carry);
    assign cv    = a ^ y ^ sum[31:0];

    always_comb begin
        logic arith, c, m1, m;
        arith = 1'b0;
        case (typ[5:1])
            5'h00, 5'h02, 5'h03, 5'h05, 5'h07: begin
                res   = sum[31:0];
                arith = 1'b1;
            end
            5'h01: res = a | b;
            5'h04: res = a & b;
            5'h06: res = a ^ b;
            5'h11: res = ext[0] ? {{16{b[15] && !typ[0]}}, b[15:0]} : {{24{b[7] && !typ[0]}}, b[7:0]};
            5'h19: res = {b[7:0], b[15:8], b[23:16], b[31:24]};
            default: res = b;
        endcase
        unique case (dsz)
            B1: begin c = cv[8];  m1 = cv[7];  m = res[7]; end
            B2: begin c = cv[16]; m1 = cv[15]; m = res[15]; end
            default: begin c = sum[32]; m1 = cv[31]; m = res[31]; end
        endcase
        st.cf  = arith && (c ^ sub);
        st.of  = arith && (c ^ m1);
        st.af  = arith && (cv[4] ^ sub);
        st.sf  = m;
        st.zf  = dsz == B1 ? res[7:0] == 8'd0 : dsz == B2 ? res[15:0] == 16'd0 : res == 32'd0;
        st.pf  = !(^res[7:0]);
        st.ezf = st.zf;
        st.ecf = st.cf;
    end
endmodule
