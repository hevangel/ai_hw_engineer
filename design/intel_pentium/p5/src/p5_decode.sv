// Scalar real-mode subset, Intel 241430-004 ch. 25.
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
    output logic [39:0] operand,
    output logic [2:0] length
);
    // ASSUMPTION: collect one packet, holding it until scalar acceptance.
    logic [2:0] count;
    logic known;
    always_comb begin
        known = 1;
        case (op)
            8'hea: length = 5;
            8'ha2, 8'ha3, 8'he8, 8'he9, 8'hb8, 8'hb9, 8'hba, 8'hbb, 8'hbc, 8'hbd, 8'hbe, 8'hbf:
                length = 3;
            8'he2, 8'h30, 8'h31, 8'h84, 8'h85, 8'h24, 8'h3c, 8'he4, 8'he6, 8'heb,
            8'hb0, 8'hb1, 8'hb2, 8'hb3, 8'hb4, 8'hb5, 8'hb6, 8'hb7:
                length = 2;
            8'h88, 8'h89, 8'h8a, 8'h8b, 8'h8c, 8'h8e, 8'h8d, 8'hff, 8'hc5: begin
                case (operand[7:6])
                    0: length = operand[2:0] == 6 ? 4 : 2;
                    1: length = 3;
                    2: length = 4;
                    default: length = 2;
                endcase
                if (op == 8'h8d || op == 8'hc5) known = operand[7:6] != 3;
                if (op == 8'hff) known = operand[7:6] != 3 && operand[5:3] == 6;
                if (op == 8'h8c || op == 8'h8e)
                    known = !operand[5] && !(op == 8'h8e && operand[5:3] == 1);
            end
            8'h0f: begin length = 4; known = operand[7:4] == 8; end
            8'h66: begin
                length = operand[7:0] == 8'hc1 ? 4 : 3;
                known = (operand[7:0] == 8'hc1 && operand[15:11] == 5'b11100) ||
                        (operand[7:0] == 8'h31 && operand[15:14] == 3);
            end
            8'hc6, 8'hc7: begin
                length = op[0] ? 6 : 5;
                known = operand[7:0] == 8'h06;
            end
            8'h81: begin length = 4; known = operand[7:3] == 5'b11000; end
            8'h83: begin length = 3; known = operand[7:3] == 5'b11000; end
            8'h80: begin length = 3; known = operand[7:3] == 5'b11111; end
            8'hf3: begin
                length = operand[7:0] == 8'h66 ? 3 : 2;
                known = operand[7:0] == 8'hab || operand[15:0] == 16'hab66;
            end
            8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57,
            8'h58, 8'h59, 8'h5a, 8'h5b, 8'h5c, 8'h5d, 8'h5e, 8'h5f,
            8'hee, 8'h1f, 8'h1e, 8'hc3, 8'hfc, 8'hfd, 8'hfa, 8'h90: length = 1;
            default: begin
                length = op[7:4] == 7 ? 2 : 1;
                known = op[7:4] == 7 || op[7:4] == 4;
            end
        endcase
        if ((op[7:1] == 7'h18 || op[7:1] == 7'h42) && operand[7:6] != 3)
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
                5: operand[39:32] <= byte_data;
                default: ;
            endcase
        end
    end
endmodule
