`ifdef FORMAL
module p5_word_decode_props (
    input logic clk,
    output logic supported_packet, rejected_packet
);
    (* anyconst *) logic [7:0] opcode, modrm, imm;
    logic [2:0] phase = 0;
    logic [2:0] modrm_length, expected_length, length;
    logic supported, valid, unsupported, byte_ready;
    logic [7:0] byte_data, op;
    logic [31:0] pc;
    logic [47:0] operand;

    always_ff @(posedge clk)
        if (phase != 7) phase <= phase + 1'b1;

    // Number of bytes including the opcode and ModR/M, before any immediate.
    always_comb begin
        case (modrm[7:6])
            0: modrm_length = modrm[2:0] == 6 ? 4 : 2;
            1: modrm_length = 3;
            2: modrm_length = 4;
            3: modrm_length = 2;
        endcase
        expected_length = opcode == 8'hc1 ? modrm_length + 3'd1 : 3'd2;
        supported = modrm[7:6] == 3 ? modrm[5:3] != 6 :
                    opcode == 8'hc1 && modrm[5:3] == 4;
        case (phase)
            1: byte_data = opcode;
            2: byte_data = modrm;
            default: byte_data = phase == expected_length ? imm : 8'hff;
        endcase
    end

    p5_decode dut (
        .clk, .rst_n(phase != 0), .byte_valid(phase != 0), .byte_ready,
        .byte_data, .byte_addr(32'h1aa53 + {29'b0, phase}),
        .valid, .unsupported, .accept(1'b0), .pc, .op, .operand, .length
    );

    assign supported_packet = phase == 7 && valid;
    assign rejected_packet = phase == 7 && unsupported;

    always_comb begin
        assume (opcode == 8'hd1 || opcode == 8'hd3 || opcode == 8'hc1);
        if (phase != 0 && phase <= expected_length)
            assert (byte_ready && !valid && !unsupported);
        if (phase > expected_length) begin
            assert (!byte_ready && valid == supported && unsupported != supported);
            assert (pc == 32'h1aa54 && op == opcode);
            assert (length == expected_length && operand[7:0] == modrm);
            if (opcode == 8'hc1) assert (operand[(expected_length-3'd2)*8 +: 8] == imm);
        end
    end
endmodule
`endif
