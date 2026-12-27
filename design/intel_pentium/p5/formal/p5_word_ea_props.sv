`ifdef FORMAL
// End-to-end proof boundary: the real p5_decode feeds a p5_ea16 instance
// through the same ModR/M and displacement bit slices used by p5_scalar.
// The scalar's registered segment caches, access qualifiers, bus FSM and ALU
// are deliberately outside this harness; see p5_word_ea_proof.md.
module p5_word_ea_props (
    input logic clk,
    output logic cover_packet_complete,
    output logic cover_memory_packet,
    output logic cover_register_packet,
    output logic cover_add_bp_si,
    output logic cover_add_direct,
    output logic cover_sub_bp_disp,
    output logic cover_negative_disp,
    output logic cover_offset_wrap
);
    (* anyconst *) logic [7:0] packet_opcode;
    (* anyconst *) logic [7:0] packet_modrm;
    (* anyconst *) logic [15:0] packet_disp;
    (* anyconst *) logic [15:0] bx, bp, si, di;
    (* anyconst *) logic [31:0] ds_base, ss_base;

    logic [4:0] cycle = 0;
    logic [2:0] accepted_bytes = 0;
    logic [2:0] held_cycles = 0;
    logic gap_seen = 0;
    logic was_stalled = 0;
    logic [92:0] previous_output = 0;
    logic rst_n, byte_valid, byte_ready, valid, unsupported, accept;
    logic [7:0] byte_data, op;
    logic [31:0] byte_addr, pc;
    logic [47:0] operand;
    logic [2:0] length, expected_length;

    logic [7:0] decoded_modrm;
    logic [15:0] decoded_disp;
    logic [1:0] decoded_mode;
    logic [2:0] decoded_rm;
    logic memory_access_enable;
    logic stack, expected_stack;
    logic [15:0] offset, expected_origin, expected_offset;
    logic [31:0] address, expected_address, selected_base;
    logic packet_complete;

    // The source presents one opcode, one ModR/M byte and only the
    // displacement bytes required by that encoding. Alternating valid cycles
    // creates a deliberate bubble between every accepted byte.
    always_comb begin
        case (packet_modrm[7:6])
            2'b00: expected_length = packet_modrm[2:0] == 3'b110 ? 3'd4 : 3'd2;
            2'b01: expected_length = 3'd3;
            2'b10: expected_length = 3'd4;
            default: expected_length = 3'd2;
        endcase
        case (accepted_bytes)
            0: byte_data = packet_opcode;
            1: byte_data = packet_modrm;
            2: byte_data = packet_disp[7:0];
            3: byte_data = packet_disp[15:8];
            default: byte_data = 8'h00;
        endcase
    end

    assign rst_n = cycle != 0;
    assign byte_valid = rst_n && cycle[0] && accepted_bytes < expected_length;
    assign byte_addr = 32'h0001dd98 + {29'b0, accepted_bytes};
    // Keep the decoded packet stable until cycle 12. This gives every
    // ModR/M addressing form the same observation point despite lengths 2-4.
    assign accept = valid && cycle >= 5'd12;
    assign packet_complete = valid && accept;

    p5_decode decode (
        .clk, .rst_n, .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .valid, .unsupported, .accept, .pc, .op, .operand, .length
    );

    // Match p5_scalar's ordinary 16-bit memory-operand wiring:
    // modrm=operand[7:0], displacement=operand[23:8], dst=modrm[2:0].
    assign decoded_modrm = operand[7:0];
    assign decoded_disp = operand[23:8];
    assign decoded_mode = decoded_modrm[7:6];
    assign decoded_rm = decoded_modrm[2:0];
    // p5_scalar's data access predicates exclude mode=3. p5_ea16's address
    // outputs are not meaningful for a register operand and are not used.
    assign memory_access_enable = valid && decoded_mode != 2'b11;

    p5_ea16 addressing (
        .mode(decoded_mode), .rm(decoded_rm), .disp(decoded_disp),
        .bx, .bp, .si, .di, .ds_base, .ss_base,
        // No override: these harnesses check default DS/SS selection.
        .es_base(32'b0), .override(2'd0),
        .stack, .offset, .address
    );

    // Independent Intel 241430-004 ch. 25 effective-address model. Word
    // additions truncate to 16 bits before the selected segment base is added.
    always_comb begin
        expected_stack = 0;
        case (packet_modrm[2:0])
            3'b000: expected_origin = bx + si;
            3'b001: expected_origin = bx + di;
            3'b010: begin expected_origin = bp + si; expected_stack = 1; end
            3'b011: begin expected_origin = bp + di; expected_stack = 1; end
            3'b100: expected_origin = si;
            3'b101: expected_origin = di;
            3'b110: begin
                expected_origin = packet_modrm[7:6] == 0 ? 16'b0 : bp;
                expected_stack = packet_modrm[7:6] != 0;
            end
            default: expected_origin = bx;
        endcase
        case (packet_modrm[7:6])
            2'b00: expected_offset = packet_modrm[2:0] == 3'b110 ? packet_disp : expected_origin;
            2'b01: expected_offset = expected_origin + {{8{packet_disp[7]}}, packet_disp[7:0]};
            default: expected_offset = expected_origin + packet_disp;
        endcase
        selected_base = expected_stack ? ss_base : ds_base;
        expected_address = selected_base + {16'b0, expected_offset};
    end

    always_ff @(posedge clk) begin
        cycle <= cycle + 1'b1;
        if (!rst_n) begin
            accepted_bytes <= 0;
            held_cycles <= 0;
            gap_seen <= 0;
            was_stalled <= 0;
            previous_output <= 0;
        end else begin
            if (byte_valid && byte_ready)
                accepted_bytes <= accepted_bytes + 1'b1;
            if (!byte_valid && accepted_bytes < expected_length)
                gap_seen <= 1;
            if (valid && !accept) begin
                if (held_cycles != 3'b111) held_cycles <= held_cycles + 1'b1;
            end else if (valid && accept) begin
                held_cycles <= 0;
            end
            was_stalled <= valid && !accept;
            previous_output <= {valid, unsupported, pc, operand, op, length};
        end
    end

    always_comb begin
        assume (packet_opcode == 8'h01 || packet_opcode == 8'h29);

        if (rst_n) begin
            assert (!unsupported);
            if (accepted_bytes < expected_length) assert (byte_ready);
            if (valid) begin
                assert (!byte_ready);
                assert (accepted_bytes == expected_length);
                assert (length == expected_length);
                assert (pc == 32'h0001dd98);
                assert (op == packet_opcode);
                assert (operand[7:0] == packet_modrm);
                assert (operand[15:8] == (expected_length >= 3 ? packet_disp[7:0] : 8'h00));
                assert (operand[23:16] == (expected_length == 4 ? packet_disp[15:8] : 8'h00));
                assert (operand[47:24] == 0);
                assert (gap_seen);

                if (decoded_mode != 2'b11) begin
                    assert (memory_access_enable);
                    assert (stack == expected_stack);
                    assert (offset == expected_offset);
                    assert (address == expected_address);
                end else begin
                    assert (!memory_access_enable);
                end
            end
            // Require every symbolic encoding to complete once, including
            // reg fields outside the directed reachability examples.
            assert (packet_complete == (cycle == 5'd12));
            if (packet_complete) assert (held_cycles >= 4);
            if (was_stalled)
                assert ({valid, unsupported, pc, operand, op, length} == previous_output);
        end
    end

    assign cover_packet_complete = packet_complete;
    assign cover_memory_packet = packet_complete && decoded_mode != 2'b11;
    assign cover_register_packet = packet_complete && decoded_mode == 2'b11;
    assign cover_add_bp_si = packet_complete && packet_opcode == 8'h01 &&
        packet_modrm == 8'h76 && packet_disp == 16'h0006 && bp == 16'h7416 &&
        si == 16'h0030 && ss_base == 32'h00010000 && ds_base == 32'h00020000 &&
        address == 32'h0001741c;
    assign cover_add_direct = packet_complete && packet_opcode == 8'h01 &&
        packet_modrm == 8'h36 && packet_disp == 16'h11d0 &&
        ds_base == 32'h00015f30 && ss_base == 32'h00010000 &&
        address == 32'h00017100;
    assign cover_sub_bp_disp = packet_complete && packet_opcode == 8'h29 &&
        packet_modrm == 8'h76 && packet_disp == 16'h0008 && bp == 16'h7416 &&
        ss_base == 32'h00010000 && address == 32'h0001741e;
    assign cover_negative_disp = packet_complete && packet_opcode == 8'h01 &&
        packet_modrm == 8'h46 && packet_disp[7:0] == 8'hff && bp == 16'h7416 &&
        ss_base == 32'h00010000 && offset == 16'h7415;
    assign cover_offset_wrap = packet_complete && packet_opcode == 8'h01 &&
        packet_modrm == 8'h47 && packet_disp[7:0] == 8'h01 && bx == 16'hffff &&
        ds_base == 32'h00010000 && offset == 16'h0000 &&
        address == 32'h00010000;
endmodule
`endif
