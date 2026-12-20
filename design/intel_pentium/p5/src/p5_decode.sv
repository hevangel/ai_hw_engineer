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
    output logic [47:0] operand,
    output logic [2:0] length
);
    // ASSUMPTION: collect one packet, holding it until scalar acceptance.
    logic [2:0] count;
    logic known;
    always_comb begin
        known = 1;
        case (op)
            8'h9a, 8'hea: length = 5;
            8'ha9, 8'hc2, 8'hca, 8'h1d, 8'h2d, 8'h05, 8'h68, 8'h0d, 8'h3d, 8'h25, 8'ha0, 8'ha1, 8'ha2, 8'ha3, 8'he8, 8'he9, 8'hb8, 8'hb9, 8'hba, 8'hbb, 8'hbc, 8'hbd, 8'hbe, 8'hbf:
                length = 3;
            8'he0, 8'h04, 8'h2c, 8'h0c, 8'hcd, 8'h6a, 8'ha8, 8'h00, 8'he2, 8'he3, 8'h30, 8'h31, 8'h84, 8'h85, 8'h24, 8'h3c, 8'he4, 8'he6, 8'heb,
            8'hb0, 8'hb1, 8'hb2, 8'hb3, 8'hb4, 8'hb5, 8'hb6, 8'hb7:
                length = 2;
            8'h11, 8'h13, 8'h86, 8'h8f, 8'h1b, 8'h22, 8'h20, 8'h87, 8'hfe, 8'h08, 8'h09, 8'h29, 8'h28, 8'h2a, 8'h01, 8'h38, 8'h33, 8'h23, 8'h2b, 8'h0b, 8'h32, 8'h39, 8'hc4, 8'h0a, 8'h02, 8'h03, 8'h3a, 8'h3b, 8'h88, 8'h89, 8'h8a, 8'h8b, 8'h8c, 8'h8e, 8'h8d, 8'hff, 8'hc5: begin
                case (operand[7:6])
                    0: length = operand[2:0] == 6 ? 4 : 2;
                    1: length = 3;
                    2: length = 4;
                    default: length = 2;
                endcase
                if (op == 8'h8f) known = operand[7:6] != 3 && operand[5:3] == 0;
                if (op == 8'hfe) known = operand[5:4] == 0;
                if (op == 8'h8d || op == 8'hc4 || op == 8'hc5) known = operand[7:6] != 3;
                if (op == 8'hff) known = operand[7:6] == 3 ? (operand[5:3] == 2 || operand[5:3] == 4) :
                    (operand[5:3] != 7);
                if (op == 8'h8c || op == 8'h8e)
                    known = operand[5:3] < 6 && !(op == 8'h8e && operand[5:3] == 1);
            end
            8'h6b: begin length = 3; known = operand[7:6] == 3; end
            8'hc8: begin length = 4; known = operand[23:16] == 0; end
            8'h0f: begin
                length = (operand[7:0] == 8'ha2 || operand[7:0] == 6) ? 2 :
                         (operand[7:1] == 0 || operand[7:0] == 8'h20 || operand[7:0] == 8'h22) ? 3 : 4;
                known = operand[7:0] == 6 ||
                        ((operand[7:0] == 8'h20 || operand[7:0] == 8'h22) && operand[15:11] == 5'b11000) ||
                        (operand[7:0] == 0 && operand[15:11] == 5'b11010) ||
                        operand[7:0] == 8'ha2 || operand[7:4] == 8 ||
                        (operand[7:0] == 8'h01 && (operand[13:11] == 4 ||
                         operand[15:11] == 5'b11110 || operand[15:8] == 8'h16 ||
                         operand[15:8] == 8'h1e));
                if (operand[7:0] == 8'h01 && operand[15:14] != 3)
                    length = operand[15:14] == 1 ? 4 :
                             (operand[15:14] == 0 && operand[10:8] != 6) ? 3 : 5;
            end
            8'h9b: length = 1;
            8'hdb: begin length = 2; known = operand[7:0] == 8'he3 || operand[7:0] == 8'he4; end
            8'hd9, 8'hdd: begin
                known = operand[7:6] != 3 && (operand[5:3] == 7 ||
                        (op == 8'hd9 && operand[5:3] == 5));
                length = operand[7:6] == 1 ? 3 :
                         (operand[7:6] == 0 && operand[2:0] != 6) ? 2 : 4;
            end
            8'h67: begin
                case (operand[7:0])
                    8'h66: begin
                        length = operand[15:8] == 8'h0f ? 6 : 5;
                        if (operand[23:8] == 16'ha536) begin
                            known = 1;
                            length = 4;
                        end else
                        known = operand[15:8] == 8'h23 ?
                                operand[23:22] == 1 && operand[18:16] != 4 :
                                operand[23:8] == 16'hb70f && operand[31:30] == 1 && operand[26:24] != 4;
                    end
                    8'h80: begin
                        length = 5;
                        known = operand[15:11] == 5'b01100 && operand[10:8] != 4;
                    end
                    default: begin
                        length = 4;
                        known = (operand[7:0] == 8'h8b || operand[7:0] == 8'h89) && operand[15:14] == 1 && operand[10:8] != 4;
                    end
                endcase
            end
            8'h66: begin
                length = 3;
                case (operand[7:0])
                    8'h25, 8'h3d: length = 6;
                    8'ha1, 8'ha3: length = 4;
                    8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47: length = 2;
                    8'h60, 8'h61, 8'hcf, 8'h9c, 8'h9d, 8'hed, 8'hef: length = 2;
                    8'h0f: begin
                        length = operand[15:8] == 8'h01 ? 6 : ((operand[15:8] == 8'hb7 && operand[23:22] == 3) || operand[15:8] == 2) ? 4 : 5;
                        known = (operand[15:8] == 8'h01 && (operand[23:16] == 8'h16 ||
                                 operand[23:16] == 8'h1e)) ||
                                (operand[15:8] == 8'hba && (operand[23:20] == 4'b1111 || operand[23:19] == 5'b11100)) ||
                                (operand[15:8] == 8'hb7 && operand[23:22] == 1 && operand[18:16] == 6) ||
                                ((operand[15:8] == 8'hb7 || operand[15:8] == 2) && operand[23:22] == 3);
                    end
                    8'hc1: begin length = 4; known = operand[15:12] == 4'b1110; end
                    8'h8b: begin
                        known = operand[15:14] == 3 || (operand[15:14] == 1 && operand[10:8] == 6);
                        if (operand[15:14] == 1) length = 4;
                    end
                    8'h03, 8'h33, 8'h85, 8'h09, 8'h31, 8'h01: known = operand[15:14] == 3;
                    8'h89: begin
                        if (operand[15:14] != 3) begin
                            length = 5;
                            known = operand[15:14] == 0 && operand[10:8] == 6;
                        end
                    end
                    8'h6b: begin length = 4; known = operand[15:14] == 3; end
                    8'hf7: known = operand[15:11] == 5'b11100;
                    default: begin
                        length = operand[7:4] == 5 ? 2 : 6;
                        known = operand[7:4] == 5 || operand[7:3] == 5'b10111;
                    end
                endcase
            end
            8'hc0: begin length = 3; known = operand[7:4] == 4'b1110; end
            8'hd2: begin length = 2; known = operand[7:3] == 5'b11100; end
            8'h36: begin
                if (operand[7:0] == 8'h66) begin
                    known = (operand[15:8] == 8'h3b ||
                             (operand[15:8] == 8'hff && operand[21:19] == 0)) && operand[23:22] != 3;
                    case (operand[23:22])
                        0: length = operand[18:16] == 6 ? 6 : 4;
                        1: length = 5;
                        default: length = 6;
                    endcase
                end else begin
                    known = ((operand[7:1] == 7'h63 && operand[13:11] == 0) ||
                             operand[7:1] == 0 || operand[7:0] == 8'h38 || operand[7:0] == 8'h3a || operand[7:0] == 8'h3b ||
                             operand[7:0] == 8'h86 || operand[7:2] == 6'h22 || (operand[7:0] == 8'hff && (!operand[13] || operand[13:11] == 6)) ||
                             (operand[7:0] == 8'h8c && !operand[13]) ||
                             (operand[7:0] == 8'hfe && operand[13:11] == 0) ||
                             operand[7:1] == 7'h62 || operand[7:0] == 8'h0b || operand[7:0] == 8'h2b || operand[7:0] == 8'h1b) &&
                            operand[15:14] != 3;
                    case (operand[15:14])
                        0: length = operand[10:8] == 6 ? 5 : 3;
                        1: length = 4;
                        2: length = 5;
                        default: length = 3;
                    endcase
                    if (operand[7:1] == 7'h63) length = length + (operand[0] ? 3'd2 : 3'd1);
                    if (((operand[7:0] == 8'h80 || operand[7:0] == 8'h83) && operand[13:11] == 7) ||
                        (operand[7:0] == 8'h80 && (operand[13:11] == 1 ||
                         operand[13:11] == 4 || operand[13:11] == 6)) ||
                        (operand[7:1] == 7'h7b && operand[13:11] == 0)) begin
                        known = operand[15:14] != 3;
                        length = length + (operand[7:0] == 8'hf7 ? 3'd2 : 3'd1);
                    end
                    if (operand[7:0] == 8'h8e)
                        known = operand[15:14] != 3 && !operand[13] && operand[13:11] != 1;
                    if (operand[7:2] == 6'h28) begin
                        known = 1;
                        length = 4;
                    end
                end
            end
            8'h26, 8'h2e: begin
                length = 3;
                known = operand[15:14] != 3 && (operand[7:0] == 8'h8a ||
                        (operand[7:1] == 7'h40 && operand[13:11] == 7) ||
                        (op == 8'h26 && ((operand[7:0] == 8'hff && (operand[13:12] == 0 || operand[13:11] == 6)) ||
                         (operand[7:0] == 8'hfe && operand[13:12] == 0) ||
                         (operand[7:0] == 8'h8e && !operand[13] && operand[13:11] != 1) ||
                         operand[7:0] == 8'h3a || (operand[7:0] == 8'h8f && operand[13:11] == 0) ||
                         (operand[7:0] == 8'h81 && operand[13:11] == 1) ||
                         operand[7:0] == 8'h01 || operand[7:0] == 8'h11 || operand[7:0] == 8'h22 || operand[7:0] == 8'h87 ||
                         (operand[7:0] == 8'h80 && operand[13:11] == 1) ||
                         operand[7:0] == 8'h85 || operand[7:0] == 8'h86 || operand[7:0] == 8'h2b || operand[7:0] == 8'h88 || operand[7:1] == 7'h62 ||
                         (operand[7:1] == 7'h63 && operand[13:11] == 0) ||
                         (operand[7:0] == 8'h8c && !operand[13]) ||
                         operand[7:1] == 7'h1c || operand[7:0] == 8'h89 ||
                         operand[7:0] == 8'h03 || operand[7:0] == 8'h13 ||
                         operand[7:0] == 8'h3b || operand[7:0] == 8'h8b ||
                         (operand[7:0] == 8'hf7 && (operand[13:11] == 4 || operand[13:11] == 6)))) ||
                        (op == 8'h2e && (operand[7:1] == 7'h1d || operand[7:1] == 7'h62 || operand[7:0] == 8'h0a ||
                         operand[7:0] == 8'h88 || operand[7:0] == 8'h89 || operand[7:0] == 8'h8b ||
                         operand[7:0] == 8'h01 || operand[7:0] == 8'h29 ||
                         (operand[7:0] == 8'h8f && operand[13:11] == 0) ||
                         (operand[7:0] == 8'h8e && !operand[13] && operand[13:11] != 1) ||
                         (operand[7:0] == 8'h8c && !operand[13]) ||
                         (operand[7:1] == 7'h63 && operand[13:11] == 0) ||
                         (operand[7:0] == 8'hfe && operand[13:12] == 0) ||
                         (operand[7:0] == 8'hff && (operand[13:12] == 0 ||
                          operand[13:11] == 3 || operand[13:12] == 2 || operand[13:11] == 6)))));
                case (operand[15:14])
                    0: if (operand[10:8] == 6) length = 5;
                    1: length = 4;
                    2: length = 5;
                    default: ;
                endcase
                if (op == 8'h26 && operand[15:0] == 16'h8b67) begin
                    known = !operand[23] && operand[18:16] == 4 && operand[31:30] == 0 &&
                            operand[29:27] != 4 && operand[26:24] != 5;
                    length = operand[22] ? 6 : 5;
                end
                if (op == 8'h26 && operand[7:0] == 8'h83 && (operand[13:11] == 0 || operand[13:11] == 7 || operand[13:11] == 2)) begin
                    known = operand[15:14] != 3;
                    length = length + 1'b1;
                end
                if (operand[7:0] == 8'h80) length = length + 1'b1;
                if (operand[7:0] == 8'h81) length = length + 3'd2;
                if (operand[7:1] == 7'h63)
                    length = length + (operand[0] ? 3'd2 : 3'd1);
                if (operand[7:1] == 7'h7b && operand[13:11] == 0) begin
                    known = operand[15:14] != 3;
                    length = length + (operand[0] ? 3'd2 : 3'd1);
                end
                if (op == 8'h2e && operand[7:0] == 8'hd7) begin
                    known = 1;
                    length = 2;
                end
                if ((op == 8'h2e && operand[7:1] == 7'h51) || operand[7:0] == 8'ha1 || operand[7:1] == 7'h51) begin
                    known = 1;
                    length = 4;
                end
            end
            8'h3e: begin
                known = (operand[7:1] == 7'h62 || operand[7:0] == 8'h8b) && operand[15:14] != 3;
                case (operand[15:14])
                    0: length = operand[10:8] == 6 ? 5 : 3;
                    1: length = 4;
                    default: length = 5;
                endcase
            end
            8'hc1, 8'hd1, 8'hd3: begin
                // Intel 241430-004, ch. 25: word register shifts and rotates.
                length = op == 8'hc1 ? 3 : 2;
                known = operand[7:6] == 3 && operand[5:3] != 6;
                if (op == 8'hc1 && operand[7:6] != 3) begin
                    known = operand[5:3] == 4;
                    length = operand[7:6] == 1 ? 4 :
                             operand[7:6] == 0 && operand[2:0] != 6 ? 3 : 5;
                end
            end
            8'hc7: begin
                known = operand[5:3] == 0 && operand[7:6] != 3;
                case (operand[7:6])
                    0: length = operand[2:0] == 6 ? 6 : 4;
                    1: length = 5;
                    default: length = 6;
                endcase
            end
            8'hc6: begin
                known = operand[7:6] != 3 && operand[5:3] == 0;
                length = operand[7:6] == 1 ? 4 :
                         (operand[7:6] == 0 && operand[2:0] != 6) ? 3 : 5;
            end
            8'h81, 8'hf6, 8'hf7: begin
                case (operand[7:6])
                    0: length = operand[2:0] == 6 ? 6 : 4;
                    1: length = 5;
                    2: length = 6;
                    default: length = 4;
                endcase
                if (op == 8'h81)
                    known = operand[5:3] == 0 || operand[5:3] == 1 || operand[5:3] == 4 ||
                            operand[7:3] == 5'b11101 ||
                            operand[5:3] == 7;
                else if (op == 8'hf7 && (operand[5:3] == 4 || operand[5:3] == 6))
                    length = length - 3'd2;
                else if ((op == 8'hf6 && (operand[7:3] == 5'b11010 || operand[7:3] == 5'b11100 || operand[7:3] == 5'b11110)) ||
                         (op == 8'hf7 && (operand[7:3] == 5'b11101 || operand[7:4] == 4'b1101)))
                    length = 2; // MUL or DIV r8, IMUL, NEG or NOT r16
                else if (operand[5:3] >= 2) begin
                    // Group 3 /2 through /7 end after ModR/M and displacement.
                    // Stop on unimplemented forms without fetching a TEST immediate.
                    length = length - 3'd2;
                    known = 0;
                end else begin
                    known = operand[5:3] == 0;
                    if (op == 8'hf6) length = length - 1'b1;
                end
            end
            8'hf2: begin length = 2; known = operand[7:0] == 8'hae || operand[7:0] == 8'ha5; end
            8'hd0: begin length = 2; known = operand[7:3] == 5'b11100 || operand[7:3] == 5'b11001 || operand[7:3] == 5'b11011 || operand[7:3] == 5'b11000 || operand[7:3] == 5'b11101; end
            8'h83, 8'h80: begin
                if (op == 8'h83)
                    known = operand[7:3] == 5'b11100 || operand[5:3] == 0 || operand[5:3] == 2 ||
                            operand[7:3] == 5'b11011 || operand[5:3] == 5 || operand[5:3] == 7;
                else known = operand[7:3] == 5'b11000 || operand[7:3] == 5'b11101 || operand[5:3] == 1 || operand[7:3] == 5'b11010 ||
                        operand[5:3] == 7 || operand[5:3] == 4 || operand[7:3] == 5'b11110;
                case (operand[7:6])
                    0: length = operand[2:0] == 6 ? 5 : 3;
                    1: length = 4;
                    2: length = 5;
                    default: length = 3;
                endcase
            end
            8'hf3: begin
                length = operand[7:0] == 8'h66 ? 3 : 2;
                known = operand[7:1] == 7'h53 || operand[7:0] == 8'h6d || operand[7:0] == 8'haa || operand[7:1] == 7'h52 || operand[7:0] == 8'hab || operand[15:0] == 16'hab66;
            end
            8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57,
            8'h58, 8'h59, 8'h5a, 8'h5b, 8'h5c, 8'h5d, 8'h5e, 8'h5f,
            8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97, 8'hab,
            8'hae, 8'ha7, 8'ha6, 8'ha4, 8'ha5, 8'h16, 8'h98, 8'haa, 8'h99, 8'hf4, 8'hf5, 8'h9e, 8'h9f, 8'hf8, 8'hf9, 8'hfb, 8'h9d, 8'h06, 8'h07, 8'hac, 8'had, 8'hcf, 8'h9c, 8'h60, 8'h61, 8'hcb, 8'hef, 8'h0e, 8'hc9, 8'hed, 8'hec, 8'hee, 8'h1f, 8'h1e, 8'hc3, 8'hfc, 8'hfd, 8'hfa, 8'h90: length = 1;
            default: begin
                length = op[7:4] == 7 ? 2 : 1;
                known = op[7:4] == 7 || op[7:4] == 4;
            end
        endcase
        if ((op == 8'h00 || op[7:1] == 7'h18 || op[7:1] == 7'h42) && operand[7:6] != 3)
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
                6: operand[47:40] <= byte_data;
                default: ;
            endcase
        end
    end
endmodule
