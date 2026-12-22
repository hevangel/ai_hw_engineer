`ifdef FORMAL
// Bounded decoder/address proof for 83 /0 ADD r/m16,imm8 and 8D /r LEA.
// p5_decode and p5_ea16 are production RTL; the expected byte stream and
// 16-bit effective-address equations are independent Intel 241430-004 models.
module p5_add_lea_props (
    input logic clk,
    output logic cover_add_bp_imm8,
    output logic cover_add_negative_imm8,
    output logic cover_lea_bp_ea,
    output logic cover_lea_bp_sp,
    output logic cover_lea_direct,
    output logic cover_lea_wrap,
    output logic cover_register_add,
    output logic cover_register_lea_rejected,
    output logic cover_contiguous_input,
    output logic cover_gapped_input
);
    // packet_is_lea=0 selects opcode 83 and constrains /0; =1 selects 8D,
    // where ModR/M.reg is the destination and mod=11 is an illegal encoding.
    (* anyconst *) logic packet_is_lea;
    (* anyconst *) logic [7:0] packet_modrm;
    (* anyconst *) logic [15:0] packet_disp;
    (* anyconst *) logic [7:0] packet_immediate;
    (* anyconst *) logic [31:0] packet_start_pc;
    (* anyconst *) logic packet_gaps;
    (* anyconst *) logic [15:0] bx, bp, si, di;
    (* anyconst *) logic [31:0] ds_base, ss_base;

    logic [4:0] cycle = 0;
    logic [2:0] accepted_bytes = 0;
    logic [2:0] displacement_bytes;
    logic [2:0] expected_length;
    logic [7:0] expected_opcode;
    logic expected_supported;

    logic rst_n, byte_valid, byte_ready, valid, unsupported, accept;
    logic [7:0] byte_data, op;
    logic [31:0] byte_addr, pc;
    logic [47:0] operand;
    logic [2:0] length;

    logic complete_seen = 0;
    logic [1:0] completion_count = 0;
    logic [1:0] accept_count = 0;
    logic packet_witness_seen = 0;
    logic gap_seen = 0;
    logic was_held = 0;
    logic [92:0] previous_output = 0;
    logic [4:0] held_cycles = 0;

    logic [7:0] decoded_modrm;
    logic [15:0] decoded_disp;
    logic [1:0] decoded_mode;
    logic [2:0] decoded_rm;
    logic [2:0] decoded_lea_destination;
    logic [7:0] decoded_immediate;
    logic [15:0] expected_signed_immediate;
    logic [15:0] signed_immediate;

    logic stack, expected_stack;
    logic [15:0] offset, expected_origin, expected_offset;
    logic [31:0] address, expected_address, selected_base;
    logic packet_complete;

    always_comb begin
        case (packet_modrm[7:6])
            2'b00: displacement_bytes = packet_modrm[2:0] == 3'b110 ? 3'd2 : 3'd0;
            2'b01: displacement_bytes = 3'd1;
            2'b10: displacement_bytes = 3'd2;
            default: displacement_bytes = 3'd0;
        endcase
        expected_length = 3'd2 + displacement_bytes + (packet_is_lea ? 3'd0 : 3'd1);
        expected_opcode = packet_is_lea ? 8'h8d : 8'h83;
        expected_supported = !packet_is_lea || packet_modrm[7:6] != 2'b11;

        decoded_modrm = operand[7:0];
        decoded_disp = operand[23:8];
        decoded_mode = decoded_modrm[7:6];
        decoded_rm = decoded_modrm[2:0];
        decoded_lea_destination = decoded_modrm[5:3];
        case (displacement_bytes)
            3'd0: decoded_immediate = operand[15:8];
            3'd1: decoded_immediate = operand[23:16];
            default: decoded_immediate = operand[31:24];
        endcase
        expected_signed_immediate = {{8{packet_immediate[7]}}, packet_immediate};
        signed_immediate = {{8{decoded_immediate[7]}}, decoded_immediate};

        // Independent 16-bit addressing table from Intel 241430-004 ch. 25.
        // All intermediate register-plus-displacement operations wrap to 16b.
        expected_stack = 0;
        case (packet_modrm[2:0])
            3'b000: expected_origin = bx + si;
            3'b001: expected_origin = bx + di;
            3'b010: begin expected_origin = bp + si; expected_stack = 1; end
            3'b011: begin expected_origin = bp + di; expected_stack = 1; end
            3'b100: expected_origin = si;
            3'b101: expected_origin = di;
            3'b110: begin
                expected_origin = packet_modrm[7:6] == 2'b00 ? 16'b0 : bp;
                expected_stack = packet_modrm[7:6] != 2'b00;
            end
            default: expected_origin = bx;
        endcase
        case (packet_modrm[7:6])
            2'b00: expected_offset = packet_modrm[2:0] == 3'b110 ? packet_disp : expected_origin;
            2'b01: expected_offset = expected_origin + {{8{packet_disp[7]}}, packet_disp[7:0]};
            2'b10: expected_offset = expected_origin + packet_disp;
            default: expected_offset = expected_origin;
        endcase
        selected_base = expected_stack ? ss_base : ds_base;
        expected_address = selected_base + {16'b0, expected_offset};
    end

    // Construct the symbolic packet independently of decoder state.
    function automatic [7:0] source_byte(input logic [2:0] index);
        integer payload_index;
        begin
            source_byte = 8'h00;
            if (index == 0)
                source_byte = expected_opcode;
            else if (index == 1)
                source_byte = packet_modrm;
            else if (index >= 2) begin
                payload_index = index - 2;
                if (payload_index < displacement_bytes) begin
                    if (payload_index == 0)
                        source_byte = packet_disp[7:0];
                    else
                        source_byte = packet_disp[15:8];
                end else if (!packet_is_lea && payload_index == displacement_bytes) begin
                    source_byte = packet_immediate;
                end
            end
        end
    endfunction

    assign rst_n = cycle != 0;
    assign byte_valid = rst_n && accepted_bytes < expected_length &&
                        (!packet_gaps || cycle[0]);
    assign byte_data = source_byte(accepted_bytes);
    assign byte_addr = packet_start_pc + {29'b0, accepted_bytes};
    assign accept = valid && cycle == 5'd18;
    assign packet_complete = (valid || unsupported) && !complete_seen;

    p5_decode decode (
        .clk, .rst_n, .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .valid, .unsupported, .accept, .pc, .op, .operand, .length
    );

    p5_ea16 addressing (
        .mode(decoded_mode), .rm(decoded_rm), .disp(decoded_disp),
        .bx, .bp, .si, .di, .ds_base, .ss_base,
        // No override: these harnesses check default DS/SS selection.
        .es_base(32'b0), .override(2'd0),
        .stack, .offset, .address
    );

    always_ff @(posedge clk) begin
        if (cycle < 5'd21) cycle <= cycle + 1'b1;
        if (!rst_n) begin
            accepted_bytes <= 0;
            complete_seen <= 0;
            completion_count <= 0;
            accept_count <= 0;
            packet_witness_seen <= 0;
            gap_seen <= 0;
            was_held <= 0;
            previous_output <= 0;
            held_cycles <= 0;
        end else begin
            if (byte_valid && byte_ready)
                accepted_bytes <= accepted_bytes + 1'b1;
            if (accepted_bytes < expected_length && !byte_valid)
                gap_seen <= 1;
            if (packet_complete) begin
                complete_seen <= 1;
                completion_count <= completion_count + 1'b1;
                if (accepted_bytes == expected_length)
                    packet_witness_seen <= 1;
            end
            if (valid && accept)
                accept_count <= accept_count + 1'b1;
            if ((valid || unsupported) && !accept) begin
                if (held_cycles != 5'b11111)
                    held_cycles <= held_cycles + 1'b1;
            end
            was_held <= (valid || unsupported) && !accept;
            previous_output <= {valid, unsupported, pc, operand, op, length};
        end
    end

    always_comb begin
        if (!packet_is_lea)
            assume (packet_modrm[5:3] == 3'b000);

        if (rst_n) begin
            assert (accepted_bytes <= expected_length);
            if (accepted_bytes < expected_length) begin
                assert (byte_ready);
                assert (!(valid || unsupported));
            end
            if (byte_valid) assert (byte_ready);

            if (valid || unsupported) begin
                assert (accepted_bytes == expected_length);
                assert (!byte_ready);
                assert (length == expected_length);
                assert (pc == packet_start_pc);
                assert (op == expected_opcode);
                assert (operand[7:0] == packet_modrm);
                assert (operand[15:8] == (expected_length > 2 ? source_byte(3'd2) : 8'h00));
                assert (operand[23:16] == (expected_length > 3 ? source_byte(3'd3) : 8'h00));
                assert (operand[31:24] == (expected_length > 4 ? source_byte(3'd4) : 8'h00));
                assert (operand[39:32] == (expected_length > 5 ? source_byte(3'd5) : 8'h00));
                assert (operand[47:40] == 8'h00);
                assert (valid == expected_supported);
                assert (unsupported == !expected_supported);
                if (packet_is_lea)
                    assert (decoded_lea_destination == packet_modrm[5:3]);
                else begin
                    assert (decoded_immediate == packet_immediate);
                    assert (signed_immediate == expected_signed_immediate);
                end
            end

            // LEA and memory ADD use the decoder's ModR/M/displacement slices.
            // The 16-bit offset is checked separately from the segment-added
            // address; LEA's architectural result is the wrapped offset.
            if (valid && decoded_mode != 2'b11) begin
                assert (stack == expected_stack);
                assert (offset == expected_offset);
                assert (address == expected_address);
                if (packet_is_lea)
                    assert (offset == expected_offset);
            end

            assert (completion_count <= 1);
            if (was_held)
                assert ({valid, unsupported, pc, operand, op, length} == previous_output);

            if (packet_gaps && cycle >= 5'd18)
                assert (gap_seen);
            if (cycle == 5'd18) begin
                assert (accepted_bytes == expected_length);
                assert (completion_count == 1);
                assert (valid || unsupported);
                assert (valid == expected_supported);
                assert (unsupported == !expected_supported);
                assert (held_cycles >= 4);
                if (expected_supported)
                    assert (accept && valid);
                else
                    assert (!accept && unsupported);
            end
            if (cycle == 5'd20) begin
                assert (completion_count == 1);
                assert (accept_count == (expected_supported ? 2'd1 : 2'd0));
            end
        end
    end

    assign cover_add_bp_imm8 = packet_witness_seen && !packet_is_lea &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'he8 && packet_immediate == 8'h08 &&
        bp == 16'h153e && ss_base == 32'h00015f30 && address == 32'h00017456;
    assign cover_add_negative_imm8 = packet_witness_seen && !packet_is_lea &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'he8 && packet_immediate == 8'hff &&
        signed_immediate == 16'hffff;
    assign cover_lea_bp_ea = packet_witness_seen && packet_is_lea &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'hea && bp == 16'h14ea &&
        offset == 16'h14d4 && address == 32'h00017404;
    assign cover_lea_bp_sp = packet_witness_seen && packet_is_lea &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'hf2 && bp == 16'h14ea &&
        offset == 16'h14dc && address == 32'h0001740c;
    assign cover_lea_direct = packet_witness_seen && packet_is_lea &&
        packet_modrm == 8'h0e && packet_disp == 16'h1234 && stack == 0 &&
        offset == 16'h1234 && address == 32'h00017164;
    assign cover_lea_wrap = packet_witness_seen && packet_is_lea &&
        packet_modrm == 8'h47 && packet_disp[7:0] == 8'h01 && bx == 16'hffff &&
        offset == 16'h0000 && address == 32'h00015f30;
    assign cover_register_add = packet_witness_seen && !packet_is_lea &&
        packet_modrm == 8'hc0 && packet_immediate == 8'h80 && signed_immediate == 16'hff80;
    assign cover_register_lea_rejected = packet_witness_seen && packet_is_lea &&
        packet_modrm == 8'hc0 && unsupported && length == 3'd2;
    assign cover_contiguous_input = packet_witness_seen && !packet_gaps;
    assign cover_gapped_input = packet_witness_seen && packet_gaps;
endmodule
`endif
