// Unprefixed real-mode subset, Intel 241430-004 ch. 25.
module p5_decode (
    input logic clk, rst_n,
    input logic byte_valid,
    output logic byte_ready,
    input logic [7:0] byte_data,
    input logic [31:0] byte_addr,
    output logic valid, unsupported,
    input logic accept,
    output logic [31:0] pc,
    output logic [7:0] op,
    output logic [31:0] operand,
    output logic [2:0] length
);
    // ASSUMPTION: collect one packet, holding it until scalar acceptance.
    logic [2:0] count;
    logic known;
    always_comb begin
        known = 1;
        case (op)
            8'hea: length = 5;
            8'he9, 8'hb8, 8'hb9, 8'hba, 8'hbb, 8'hbc, 8'hbd, 8'hbe, 8'hbf:
                length = 3;
            8'h31, 8'h88, 8'h89, 8'h3c, 8'he4, 8'he6, 8'heb, 8'h73, 8'h74, 8'h75,
            8'hb0, 8'hb1, 8'hb2, 8'hb3, 8'hb4, 8'hb5, 8'hb6, 8'hb7:
                length = 2;
            8'hfa, 8'h90: length = 1;
            default: begin length = 1; known = 0; end
        endcase
        if ((op == 8'h31 || op == 8'h88 || op == 8'h89) && operand[7:6] != 3)
            known = 0;
    end
    assign byte_ready = count == 0 || count < length;
    assign valid = !byte_ready && known;
    assign unsupported = !byte_ready && !known;

    always_ff @(posedge clk) begin
        if (!rst_n || (valid && accept)) count <= 0;
        else if (byte_ready && byte_valid) begin
            count <= count + 1'b1;
            case (count)
                0: begin
                    op <= byte_data;
                    pc <= byte_addr;
                    operand <= 0;
                end
                1: operand[7:0] <= byte_data;
                2: operand[15:8] <= byte_data;
                3: operand[23:16] <= byte_data;
                4: operand[31:24] <= byte_data;
                default: ;
            endcase
        end
    end
endmodule
