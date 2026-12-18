// Intel 241430-004, 16-bit ModR/M addressing. No segment override.
module p5_ea16 (
    input logic [1:0] mode,
    input logic [2:0] rm,
    input logic [15:0] disp, bx, bp, si, di,
    input logic [31:0] ds_base, ss_base,
    output logic stack,
    output logic [15:0] offset,
    output logic [31:0] address
);
    logic [15:0] origin;
    always_comb begin
        stack = 0;
        case (rm)
            0: origin = bx + si;
            1: origin = bx + di;
            2: begin origin = bp + si; stack = 1; end
            3: begin origin = bp + di; stack = 1; end
            4: origin = si;
            5: origin = di;
            6: begin origin = mode == 0 ? 0 : bp; stack = mode != 0; end
            7: origin = bx;
        endcase
        case (mode)
            0: offset = rm == 6 ? disp : origin;
            1: offset = origin + {{8{disp[7]}}, disp[7:0]};
            default: offset = origin + disp;
        endcase
        address = (stack ? ss_base : ds_base) + {16'b0, offset};
    end
endmodule
