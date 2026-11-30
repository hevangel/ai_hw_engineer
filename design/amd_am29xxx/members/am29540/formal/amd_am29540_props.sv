// amd_am29540_props.sv — Formal properties included inside amd_am29540 under `ifdef FORMAL

reg        f_past_valid = 1'b0;
reg [1:0]  f_prev_cmd;
reg [3:0]  f_prev_col;
reg [14:0] f_prev_row;
reg [15:0] f_prev_offset;
reg        f_prev_rvi_sticky;
reg [15:0] f_prev_a_i;
reg        f_prev_fft_comp;
reg        f_prev_as_rvi;
reg        f_prev_radix4;

always @(posedge cp_i) begin
    f_past_valid      <= 1'b1;
    f_prev_cmd        <= {i1_i, i0_i};
    f_prev_col        <= col_q;
    f_prev_row        <= row_q;
    f_prev_offset     <= offset_q;
    f_prev_rvi_sticky <= rvi_sticky_q;
    f_prev_a_i        <= a_i;
    f_prev_fft_comp   <= fft_comp_o;
    f_prev_as_rvi     <= as_is_rvi;
    f_prev_radix4     <= radix4_q;
end

// Assume valid initial latch open & RESET at first clock edge in formal
always @* begin
    if (!f_past_valid) begin
        assume (tsel_n_i == 1'b0 && tstrb_n_i == 1'b0);
        assume (sel_n_i == 1'b0 && strb_n_i == 1'b0);
        assume (i1_i == 1'b0 && i0_i == 1'b1);
    end
end

// clk2fflogic: force cp_i to toggle each global step so the clock cannot
// stall indefinitely (otherwise induction starts from stale shadow state).
reg f_gc_valid = 1'b0;
reg f_gc_cp;
always @($global_clock) begin
    f_gc_valid <= 1'b1;
    f_gc_cp    <= cp_i;
    if (f_gc_valid) begin
        assume (cp_i != f_gc_cp);
    end
end

// Combinational invariants
always @* begin
    assert (a_oe_o == ~oe_i);
    if (fft_comp_o) begin
        assert (it_comp_o == 1'b1);
    end
    // Radix-2 CONST1..3 & CONST1.S keep A15 = 0
    if (!radix4_q && as_i[3:2] == 2'b10) begin
        assert (a_o[15] == 1'b0);
    end
end

// Sequential instruction invariants checked after first cp_i edge
always @(posedge cp_i) begin
    if (f_past_valid) begin
        case (f_prev_cmd)
            2'b00: begin // HOLD
                assert (col_q == f_prev_col);
                assert (row_q == f_prev_row);
                assert (offset_q == f_prev_offset);
                assert (rvi_sticky_q == f_prev_rvi_sticky);
            end
            2'b01: begin // RESET
                assert (col_q == 4'd0);
                assert (row_q == 15'd0);
                assert (offset_q == 16'h0000);
                assert (rvi_sticky_q == 1'b0);
            end
            2'b10: begin // RESET/LOAD
                assert (col_q == 4'd0);
                assert (row_q == 15'd0);
                assert (offset_q == f_prev_a_i);
                assert (rvi_sticky_q == 1'b0);
            end
            2'b11: begin // COUNT
                assert (offset_q == f_prev_offset);
                if (f_prev_fft_comp) begin
                    assert (col_q == 4'd0);
                    assert (row_q == 15'd0);
                end
                if (f_prev_as_rvi && !f_prev_radix4) begin
                    assert (rvi_sticky_q == 1'b1);
                end
            end
        endcase

        // Non-vacuous functional covers
        cover (fft_comp_o && !radix4_q && tl_q == 4'd2);
        cover (fft_comp_o && radix4_q && tl_q == 4'd3);
        cover (as_i[3:2] == 2'b11 && even_odd_o == 1'b1 && !radix4_q);
        cover (as_i == 4'd11 && offset_q == 16'hA000 && a_o[15:12] == 4'h7);
        cover (!a_oe_o && offset_q != 16'h0000);
    end
end
