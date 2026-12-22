// Address generation for one instruction: offset and segment of the ModR/M
// operand. Intel 241430-004 tables 25-2 and 25-3.
/* verilator lint_off UNUSEDSIGNAL */
module p5_agu import p5_pkg::*; (
    input  packet_t d,
    input  logic [7:0][31:0] r,
    output logic [31:0] off,
    output logic [2:0] seg
);
/* verilator lint_on UNUSEDSIGNAL */
    logic [1:0] mod;
    logic [2:0] rm;
    logic stack;
    assign mod = d.modrm[7:6];
    assign rm = d.modrm[2:0];
    always_comb begin
        logic [31:0] b, x, sd;
        logic [15:0] o;
        b = 0;
        x = 0;
        o = 0;
        stack = 0;
        sd = {{24{d.disp[7]}}, d.disp[7:0]};
        if (d.asz) begin
            if (rm == 4) begin
                if (!(mod == 0 && d.sib[2:0] == 5)) begin
                    b = r[d.sib[2:0]];
                    stack = d.sib[2:0] == 4 || d.sib[2:0] == 5;
                end
                if (d.sib[5:3] != 4) x = r[d.sib[5:3]] << d.sib[7:6];
            end else if (!(mod == 0 && rm == 5)) begin
                b = r[rm];
                stack = rm == 5;
            end
            off = b + x + (mod == 1 ? sd : (mod == 2 || (mod == 0 && (rm == 5 ||
                  (rm == 4 && d.sib[2:0] == 5)))) ? d.disp : 32'd0);
        end else begin
            case (rm)
                0: o = r[3][15:0] + r[6][15:0];
                1: o = r[3][15:0] + r[7][15:0];
                2: begin o = r[5][15:0] + r[6][15:0]; stack = 1; end
                3: begin o = r[5][15:0] + r[7][15:0]; stack = 1; end
                4: o = r[6][15:0];
                5: o = r[7][15:0];
                6: begin o = mod == 0 ? 16'd0 : r[5][15:0]; stack = mod != 0; end
                default: o = r[3][15:0];
            endcase
            if (mod == 1) o = o + sd[15:0];
            else if (mod == 2 || (mod == 0 && rm == 6)) o = o + d.disp[15:0];
            off = {16'b0, o};
        end
        seg = d.segv ? d.seg : stack ? 3'd2 : 3'd3;
    end
endmodule
