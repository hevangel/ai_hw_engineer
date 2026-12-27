`ifdef FORMAL
// Bounded proof of packet collection for ES immediate stores and F6/F7.
// p5_decode is production RTL. Expected packet bytes and lengths below are
// derived independently from Intel 241430-004, ch. 25.
module p5_imm_packet_props (
    input logic clk,
    output logic cover_packet_complete,
    output logic cover_es_c6_07,
    output logic cover_es_c7_seven,
    output logic cover_f6_test_memory,
    output logic cover_f7_test_register,
    output logic cover_negative_disp8,
    output logic cover_illegal_c6_extension,
    output logic cover_illegal_c7_extension,
    output logic cover_f6_other_group,
    output logic cover_f7_other_group
);
    // 0: ES:C6 /0, 1: ES:C7 /0, 2: F6 /0, 3: F7 /0.
    // For ES stores, all ModR/M reg fields are included so /1..7 are checked
    // as illegal extensions. For F6/F7, group_mode selects /0 alone or /0 and
    // the other architecturally defined group functions /2..7.
    (* anyconst *) logic [1:0] packet_family;
    (* anyconst *) logic [7:0] packet_modrm;
    (* anyconst *) logic [15:0] packet_disp;
    (* anyconst *) logic [15:0] packet_immediate;
    (* anyconst *) logic [31:0] packet_start_pc;
    (* anyconst *) logic packet_gaps;
    (* anyconst *) logic packet_group_mode;

    logic [4:0] cycle = 0;
    logic [3:0] received = 0;
    logic [3:0] header_bytes;
    logic [2:0] displacement_bytes;
    logic [2:0] immediate_bytes;
    logic [3:0] expected_length;
    logic [7:0] expected_first_byte;
    logic [7:0] expected_inner_opcode;
    logic is_es_packet;
    logic is_test_packet;
    logic other_valid_group;
    logic expected_supported;
    logic illegal_es_extension;

    logic rst_n, byte_valid, byte_ready, valid, unsupported, accept;
    logic [7:0] byte_data, op;
    logic [31:0] byte_addr, pc;
    logic [47:0] operand;
    logic [2:0] length;

    logic packet_complete;
    logic complete_seen = 0;
    logic [1:0] completion_count = 0;
    logic [1:0] accept_count = 0;
    logic packet_witness_seen = 0;
    logic gap_seen = 0;
    logic was_held = 0;
    logic [92:0] previous_output = 0;
    logic [4:0] held_cycles = 0;

    always_comb begin
        is_es_packet = packet_family < 2;
        is_test_packet = packet_family >= 2 && packet_modrm[5:3] == 0;
        other_valid_group = packet_family >= 2 && packet_modrm[5:3] >= 2;
        illegal_es_extension = is_es_packet && packet_modrm[5:3] != 0;
        expected_supported = (is_es_packet && packet_modrm[5:3] == 0) ||
                             is_test_packet;

        header_bytes = is_es_packet ? 4'd3 : 4'd2;
        displacement_bytes = 0;
        case (packet_modrm[7:6])
            2'b00: displacement_bytes = packet_modrm[2:0] == 3'b110 ? 3'd2 : 3'd0;
            2'b01: displacement_bytes = 3'd1;
            2'b10: displacement_bytes = 3'd2;
            default: displacement_bytes = 3'd0;
        endcase

        if (is_es_packet)
            immediate_bytes = packet_family == 0 ? 3'd1 : 3'd2;
        else if (packet_modrm[5:3] == 0)
            immediate_bytes = packet_family == 2 ? 3'd1 : 3'd2;
        else
            immediate_bytes = 0;
        expected_length = header_bytes + displacement_bytes + immediate_bytes;

        expected_first_byte = is_es_packet ? 8'h26 :
                              packet_family == 2 ? 8'hf6 : 8'hf7;
        expected_inner_opcode = packet_family == 0 ? 8'hc6 : 8'hc7;
    end

    // Construct the byte stream from the symbolic instruction fields. This
    // function is the independent source model, not a copy of decoder logic.
    function automatic [7:0] source_byte(input logic [3:0] index);
        integer payload_index;
        begin
            source_byte = 8'h00;
            if (index == 0)
                source_byte = expected_first_byte;
            else if (is_es_packet && index == 1)
                source_byte = expected_inner_opcode;
            else if (index == header_bytes - 1'b1)
                source_byte = packet_modrm;
            else if (index >= header_bytes) begin
                payload_index = index - header_bytes;
                if (payload_index < displacement_bytes) begin
                    if (payload_index == 0)
                        source_byte = packet_disp[7:0];
                    else
                        source_byte = packet_disp[15:8];
                end else begin
                    payload_index = payload_index - displacement_bytes;
                    if (payload_index == 0)
                        source_byte = packet_immediate[7:0];
                    else if (payload_index == 1)
                        source_byte = packet_immediate[15:8];
                end
            end
        end
    endfunction

    assign rst_n = cycle != 0;
    assign byte_valid = rst_n && received < expected_length &&
                        (!packet_gaps || cycle[0]);
    assign byte_data = source_byte(received);
    assign byte_addr = packet_start_pc + {28'b0, received};
    assign accept = valid && cycle == 5'd18;
    assign packet_complete = (valid || unsupported) && !complete_seen;

    p5_decode decode (
        .clk, .rst_n, .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .valid, .unsupported, .accept, .pc, .op, .operand, .length
    );

    always_ff @(posedge clk) begin
        if (cycle < 5'd21) cycle <= cycle + 1'b1;
        if (!rst_n) begin
            received <= 0;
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
                received <= received + 1'b1;
            if (received < expected_length && !byte_valid)
                gap_seen <= 1;
            if (packet_complete) begin
                complete_seen <= 1;
                completion_count <= completion_count + 1'b1;
                if (received == expected_length)
                    packet_witness_seen <= 1;
            end
            if (valid && accept)
                accept_count <= accept_count + 1'b1;
            if ((valid || unsupported) && !accept) begin
                if (held_cycles != 5'b11111) held_cycles <= held_cycles + 1'b1;
            end
            was_held <= (valid || unsupported) && !accept;
            previous_output <= {valid, unsupported, pc, operand, op, length};
        end
    end

    always_comb begin
        // The addressing mode is limited to memory for the ES stores in this
        // assignment. All r/m memory forms and all C6/C7 group extensions are
        // otherwise unconstrained. F6/F7 /1 is reserved by Intel; /0 and the
        // valid /2..7 group functions are checked separately.
        if (is_es_packet)
            assume (packet_modrm[7:6] != 2'b11);
        else if (packet_group_mode)
            assume (packet_modrm[5:3] == 0 || packet_modrm[5:3] >= 2);
        else
            assume (packet_modrm[5:3] == 0);

        if (rst_n) begin
            assert (received <= expected_length);
            if (received < expected_length) begin
                // Every remaining byte must still be accepted. This catches
                // a decoder that stops before a displacement or immediate.
                assert (byte_ready);
                assert (!(valid || unsupported));
            end
            if (byte_valid) assert (byte_ready);

            if (valid || unsupported) begin
                assert (received == expected_length);
                assert (!byte_ready);
                assert (length == expected_length[2:0]);
                assert (pc == packet_start_pc);
                assert (op == expected_first_byte);
                assert (operand[7:0] == source_byte(4'd1));
                assert (operand[15:8] ==
                        (expected_length > 2 ? source_byte(4'd2) : 8'h00));
                assert (operand[23:16] ==
                        (expected_length > 3 ? source_byte(4'd3) : 8'h00));
                assert (operand[31:24] ==
                        (expected_length > 4 ? source_byte(4'd4) : 8'h00));
                assert (operand[39:32] ==
                        (expected_length > 5 ? source_byte(4'd5) : 8'h00));
                assert (operand[47:40] ==
                        (expected_length > 6 ? source_byte(4'd6) : 8'h00));

                // /2..7 are defined F6/F7 arithmetic operations, but may be
                // unsupported by the execution subset. Their ModR/M group
                // must not be interpreted as a TEST immediate.
                if (other_valid_group)
                    assert (immediate_bytes == 0 && operand[7:3] == packet_modrm[7:3]);
                if (is_test_packet)
                    assert (valid && !unsupported);
                if (illegal_es_extension)
                    assert (unsupported && !valid);
                if (is_es_packet && !illegal_es_extension)
                    assert (valid && !unsupported);
            end

            assert (completion_count <= 1);
            if (was_held)
                assert ({valid, unsupported, pc, operand, op, length} == previous_output);

            // The finite source schedule delivers every packet by cycle 18,
            // then releases valid packets once. Gapped and contiguous input
            // are both covered by the symbolic packet_gaps bit.
            if (packet_gaps && cycle >= 5'd18)
                assert (gap_seen);
            if (cycle == 5'd18) begin
                assert (received == expected_length);
                assert (completion_count == 1);
                assert (valid || unsupported);
                if (expected_supported) begin
                    assert (valid && !unsupported && accept);
                    assert (held_cycles >= 4);
                end
                if (illegal_es_extension)
                    assert (unsupported && !valid && !accept);
            end
            if (cycle == 5'd20) begin
                assert (completion_count == 1);
                if (expected_supported)
                    assert (accept_count == 1);
                if (illegal_es_extension)
                    assert (accept_count == 0 && unsupported);
            end
        end
    end

    assign cover_packet_complete = packet_witness_seen;
    assign cover_es_c6_07 = packet_witness_seen && packet_family == 0 &&
        packet_modrm == 8'h07 && packet_disp == 16'h0000 &&
        packet_immediate == 16'h0001;
    assign cover_es_c7_seven = packet_witness_seen && packet_family == 1 &&
        packet_modrm == 8'h87 && packet_disp == 16'h1234 &&
        packet_immediate == 16'h5678;
    assign cover_f6_test_memory = packet_witness_seen && packet_family == 2 &&
        packet_modrm == 8'h06 && packet_disp == 16'h11eb &&
        packet_immediate == 16'h0040;
    assign cover_f7_test_register = packet_witness_seen && packet_family == 3 &&
        packet_modrm == 8'hc6 && packet_immediate == 16'h000f;
    assign cover_negative_disp8 = packet_witness_seen && packet_family == 2 &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'hff &&
        packet_immediate[7:0] == 8'h40;
    assign cover_illegal_c6_extension = packet_witness_seen && packet_family == 0 &&
        packet_modrm == 8'h0f && packet_immediate[7:0] == 8'h01;
    assign cover_illegal_c7_extension = packet_witness_seen && packet_family == 1 &&
        packet_modrm == 8'h0f && packet_immediate == 16'h1234;
    assign cover_f6_other_group = packet_witness_seen && packet_family == 2 &&
        packet_group_mode && packet_modrm == 8'h10;
    assign cover_f7_other_group = packet_witness_seen && packet_family == 3 &&
        packet_group_mode && packet_modrm == 8'h10;
endmodule
`endif
