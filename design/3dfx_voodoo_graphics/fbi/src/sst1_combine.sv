// The FBI and TMU share the subtract, multiply, add and invert equation.
// m4/m5 carry texture alpha/color at the FBI and detail/LOD at a TMU.
module sst1_combine (
    input logic [31:0] local_argb, other_argb,
    input logic [7:0] m4,
    input logic [23:0] m5,
    input logic [8:0] rgb_op, alpha_op,
    output logic [31:0] result
);
    for (genvar i = 0; i < 4; i++) begin : channel
        logic [8:0] op;
        logic [7:0] a, b, factor, addend;
        logic signed [17:0] product;
        logic signed [10:0] sum;
        assign op = i == 3 ? alpha_op : rgb_op;
        assign a = local_argb[i*8 +: 8];
        assign b = other_argb[i*8 +: 8];
        always_comb begin
            case (op[4:2])
                1: factor = a;
                2: factor = other_argb[31:24];
                3: factor = local_argb[31:24];
                4: factor = m4;
                5: factor = i == 3 ? m5[7:0] : m5[(i%3)*8 +: 8];
                default: factor = 0;
            endcase
            if (!op[5]) factor = ~factor;
            case (op[7:6])
                1: addend = a;
                2: addend = local_argb[31:24];
                default: addend = 0;
            endcase
            product = ($signed({10'b0,op[0] ? 8'd0 : b}) -
                       $signed({10'b0,op[1] ? a : 8'd0})) *
                      ($signed({10'b0,factor}) + 18'sd1);
            sum = 11'(product >>> 8) + $signed({3'b0,addend});
            result[i*8 +: 8] = (sum < 0 ? 8'h00 : sum > 255 ? 8'hff : sum[7:0])
                               ^ {8{op[8]}};
        end
    end
endmodule
