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
    output logic [2:0] length,
    // Execution view: the packet without a stripped segment override.
    output logic [7:0] exec_op,
    output logic [47:0] exec_operand,
    output logic [1:0] override,
    output logic [2:0] body_length
);
    // Intel 241430-004 ch. 25: an ES, SS or DS override on a ModR/M
    // arithmetic, logic, MOV, shift, group 3 or INC/DEC memory form selects
    // only the data segment. Strip it here so the execution unit sees the
    // unprefixed instruction (exec_op, exec_operand) with override = 1 (ES),
    // 2 (SS) or 3 (DS). op, operand, pc and length describe the raw packet.
    function automatic logic alu_modrm(input logic [7:0] code, input logic [1:0] reg_bits);
        alu_modrm = (code[7:6] == 2'b00 && !code[2]) || code[7:2] == 6'b100000 ||
               code[7:2] == 6'b100001 || code[7:2] == 6'b100010 ||
               code[7:2] == 6'b110100 || code[7:1] == 7'h60 || code[7:1] == 7'h63 ||
               code[7:1] == 7'h7b || code == 8'hfe || (code == 8'hff && reg_bits == 0);
    endfunction
    logic [7:0] raw_op;
    logic raw_known, view_known, known, candidate;
    logic [47:0] raw_operand;
    logic strip;
    // Strip only when the unprefixed form is implemented; otherwise keep the
    // dedicated prefixed paths.
    assign candidate = (raw_op == 8'h26 || raw_op == 8'h36 || raw_op == 8'h3e) &&
                       alu_modrm(raw_operand[7:0], raw_operand[13:12]) && raw_operand[15:14] != 3;
    assign strip = candidate && view_known;
    assign override = !strip ? 2'd0 : raw_op == 8'h26 ? 2'd1 : raw_op == 8'h36 ? 2'd2 : 2'd3;
    assign op = raw_op;
    assign operand = raw_operand;
    assign exec_op = strip ? raw_operand[7:0] : raw_op;
    assign exec_operand = strip ? {8'b0, raw_operand[47:8]} : raw_operand;

    // ASSUMPTION: collect one packet, holding it until scalar acceptance.
    logic [2:0] count;
    logic [2:0] raw_length, view_length;
    p5_decode_length raw_view (.op(raw_op), .operand(raw_operand), .known(raw_known), .body_length(raw_length));
    p5_decode_length stripped_view (.op(raw_operand[7:0]), .operand({8'b0, raw_operand[47:8]}),
                                    .known(view_known), .body_length(view_length));
    assign known = strip ? view_known : raw_known;
    assign body_length = strip ? view_length : raw_length;
    assign length = body_length + {2'b0, strip};
    assign byte_ready = count == 0 || count < length;
    assign valid = !byte_ready && known;
    assign unsupported = !byte_ready && !known;

    always_ff @(posedge clk) begin
        if (!rst_n || (valid && accept)) count <= 0;
        else if (byte_ready && byte_valid) begin
            count <= count + 1'b1;
            case (count)
                0: begin
                    raw_op <= byte_data;
                    pc <= byte_addr;
                    raw_operand <= 0;
                end
                1: raw_operand[7:0] <= byte_data;
                2: raw_operand[15:8] <= byte_data;
                3: raw_operand[23:16] <= byte_data;
                4: raw_operand[31:24] <= byte_data;
                5: raw_operand[39:32] <= byte_data;
                6: raw_operand[47:40] <= byte_data;
                default: ;
            endcase
        end
    end
endmodule
