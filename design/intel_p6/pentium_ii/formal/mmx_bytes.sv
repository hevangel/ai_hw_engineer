// A ninth bit reveals unsigned carry/borrow and signed overflow.
module mmx_bytes(input logic [63:0] a, b, input logic [7:0] opcode, output logic ok);
    logic valid;
    logic [63:0] result, expected;
    p2_mmx_alu dut (.*);
    for (genvar i = 0; i < 8; i++) begin : g_lane
        wire [7:0] x = a[8*i+:8];
        wire [7:0] y = b[8*i+:8];
        wire [8:0] u = opcode[2] ? {1'b0,x}+{1'b0,y} : {1'b0,x}-{1'b0,y};
        wire [8:0] s = opcode[2] ? {x[7],x}+{y[7],y} : {x[7],x}-{y[7],y};
        wire [63:0] source = i%2 == 0 ? a : b;
        always_comb case (opcode)
            8'h60: expected[8*i+:8] = source[8*(i/2)+:8];
            8'h68: expected[8*i+:8] = source[32+8*(i/2)+:8];
            8'hfc, 8'hf8: expected[8*i+:8] = u[7:0];
            8'hdc, 8'hd8: expected[8*i+:8] = u[8] ? {8{opcode[2]}} : u[7:0];
            default: expected[8*i+:8] = s[8] == s[7] ? s[7:0] : {s[8],{7{~s[8]}}};
        endcase
    end
    assign ok = valid && result == expected;
endmodule
