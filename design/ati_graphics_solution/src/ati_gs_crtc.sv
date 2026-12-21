// MC6845-compatible CRT controller for the ATI Graphics Solution model.
// Source: Motorola MC6845 data sheet (spec T1). All state advances on
// cclk_en, the character-clock enable supplied by the card.
module ati_gs_crtc (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        cclk_en,
    // CPU access: index write, data write, data read value.
    input  logic        idx_wr,
    input  logic        data_wr,
    input  logic [7:0]  din,
    output logic [7:0]  dout,
    // Timing outputs, valid for the whole current character period.
    output logic [13:0] ma,
    output logic [4:0]  ra,
    output logic        de,
    output logic        hsync,
    output logic        vsync,
    output logic        cursor,
    output logic        field_start,   // one cclk_en pulse when vsync begins
    output logic [4:0]  max_scan       // R9, used by the font selection
);
    logic [4:0] idx;
    logic [7:0] r0_htotal, r1_hdisp, r2_hsync_pos;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0] r3_sync_width;  // [7:4] vsync width: fixed 16 lines on the MC6845
    logic [1:0] r8_interlace;   // stored only (spec A6)
    /* verilator lint_on UNUSEDSIGNAL */
    logic [6:0] r4_vtotal, r6_vdisp, r7_vsync_pos;
    logic [4:0] r5_vadjust, r9_max_scan, r11_cursor_end;
    logic [6:0] r10_cursor_start;
    logic [5:0] r12_start_hi, r14_cursor_hi;
    logic [7:0] r13_start_lo, r15_cursor_lo;

    // Register file ---------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            idx <= '0;
            r0_htotal <= '0; r1_hdisp <= '0; r2_hsync_pos <= '0; r3_sync_width <= '0;
            r4_vtotal <= '0; r5_vadjust <= '0; r6_vdisp <= '0; r7_vsync_pos <= '0;
            r8_interlace <= '0; r9_max_scan <= '0; r10_cursor_start <= '0;
            r11_cursor_end <= '0; r12_start_hi <= '0; r13_start_lo <= '0;
            r14_cursor_hi <= '0; r15_cursor_lo <= '0;
        end else begin
            if (idx_wr) idx <= din[4:0];
            if (data_wr) begin
                unique case (idx)
                    5'd0:  r0_htotal        <= din;
                    5'd1:  r1_hdisp         <= din;
                    5'd2:  r2_hsync_pos     <= din;
                    5'd3:  r3_sync_width    <= din;
                    5'd4:  r4_vtotal        <= din[6:0];
                    5'd5:  r5_vadjust       <= din[4:0];
                    5'd6:  r6_vdisp         <= din[6:0];
                    5'd7:  r7_vsync_pos     <= din[6:0];
                    // ASSUMPTION: interlace is stored only (spec A6).
                    5'd8:  r8_interlace     <= din[1:0];
                    5'd9:  r9_max_scan      <= din[4:0];
                    5'd10: r10_cursor_start <= din[6:0];
                    5'd11: r11_cursor_end   <= din[4:0];
                    5'd12: r12_start_hi     <= din[5:0];
                    5'd13: r13_start_lo     <= din;
                    5'd14: r14_cursor_hi    <= din[5:0];
                    5'd15: r15_cursor_lo    <= din;
                    default: ;  // R16/R17 are read-only; 18-31 do not exist
                endcase
            end
        end
    end

    // Only the cursor registers read back.
    // ASSUMPTION: no light pen; R16/R17 read as zero (spec A10).
    always_comb begin
        unique case (idx)
            5'd14:   dout = {2'b00, r14_cursor_hi};
            5'd15:   dout = r15_cursor_lo;
            default: dout = 8'h00;
        endcase
    end

    // Counters --------------------------------------------------------------
    logic [7:0]  h;
    logic [6:0]  row;
    logic        in_adjust;
    logic        vs_active;
    logic [3:0]  vs_count;
    logic [13:0] row_start;
    logic [4:0]  field_count;

    logic [13:0] start_addr, cursor_addr;
    assign start_addr  = {r12_start_hi, r13_start_lo};
    assign cursor_addr = {r14_cursor_hi, r15_cursor_lo};

    logic h_end, row_end, frame_end, next_row_is_vsync;
    assign h_end     = (h == r0_htotal);
    assign row_end   = !in_adjust && (ra == r9_max_scan);
    // The frame ends after the last scan line of row R4 when R5 is zero, or
    // after R5 adjust lines.
    assign frame_end = in_adjust ? (ra == r5_vadjust - 5'd1)
                                 : (row_end && row == r4_vtotal && r5_vadjust == 5'd0);
    // Vsync starts at scan line 0 of character row R7.
    always_comb begin
        if (frame_end)    next_row_is_vsync = (r7_vsync_pos == 7'd0);
        else if (row_end) next_row_is_vsync = !(row == r4_vtotal) && (row + 7'd1 == r7_vsync_pos);
        else              next_row_is_vsync = 1'b0;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            h <= '0; row <= '0; ra <= '0; in_adjust <= 1'b0;
            vs_active <= 1'b0; vs_count <= '0;
            ma <= '0; row_start <= '0; field_start <= 1'b0; field_count <= '0;
        end else begin
            field_start <= 1'b0;
            if (cclk_en) begin
                if (!h_end) begin
                    h  <= h + 8'd1;
                    ma <= ma + 14'd1;
                end else begin
                    h <= '0;
                    // Vertical sync: 16 scan lines (MC6845 fixed width).
                    if (vs_active) begin
                        vs_count <= vs_count + 4'd1;
                        if (vs_count == 4'd15) vs_active <= 1'b0;
                    end
                    if (next_row_is_vsync) begin
                        vs_active   <= 1'b1;
                        vs_count    <= '0;
                        field_start <= 1'b1;
                        field_count <= field_count + 5'd1;
                    end
                    if (frame_end) begin
                        row <= '0; ra <= '0; in_adjust <= 1'b0;
                        row_start <= start_addr;
                        ma <= start_addr;
                    end else if (row_end) begin
                        ra <= '0;
                        row_start <= row_start + {6'd0, r1_hdisp};
                        ma <= row_start + {6'd0, r1_hdisp};
                        if (row == r4_vtotal) in_adjust <= 1'b1;
                        else                  row <= row + 7'd1;
                    end else begin
                        ra <= ra + 5'd1;
                        ma <= row_start;
                    end
                end
            end
        end
    end

    // Outputs ---------------------------------------------------------------
    logic [8:0] hs_end;
    logic [4:0] hs_width;
    assign hs_width = (r3_sync_width[3:0] == 4'd0) ? 5'd16 : {1'b0, r3_sync_width[3:0]};
    assign hs_end   = {1'b0, r2_hsync_pos} + {4'd0, hs_width};
    assign hsync    = (h >= r2_hsync_pos) && ({1'b0, h} < hs_end);
    assign vsync    = vs_active;
    assign de       = (h < r1_hdisp) && !in_adjust && (row < r6_vdisp);
    assign max_scan = r9_max_scan;

    logic cursor_blink_ok;
    always_comb begin
        unique case (r10_cursor_start[6:5])
            2'b00: cursor_blink_ok = 1'b1;
            2'b01: cursor_blink_ok = 1'b0;
            2'b10: cursor_blink_ok = field_count[3];
            2'b11: cursor_blink_ok = field_count[4];
        endcase
    end
    assign cursor = de && cursor_blink_ok && (ma == cursor_addr)
                    && (ra >= r10_cursor_start[4:0]) && (ra <= r11_cursor_end);

`ifdef FORMAL
    logic f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if (!f_past_valid) assume (!rst_n);
    always_ff @(posedge clk) if (f_past_valid && $past(rst_n) && rst_n) begin
        // A character step at the horizontal total wraps the counter to 0.
        if ($past(cclk_en) && $past(h_end)) assert (h == 8'd0);
        // Counters hold still between character-clock enables.
        if (!$past(cclk_en)) assert (h == $past(h) && ma == $past(ma) && ra == $past(ra));
        // field_start is caused by a character step and begins a vsync.
        // (With degenerate registers, e.g. R0=R4=R7=R9=0, fields may start on
        // consecutive character clocks, so it is not asserted to be isolated.)
        if (field_start) assert ($past(cclk_en) && vs_active && vs_count == 4'd0);
        // Vsync can only begin at the start of a scan line (h wrapped to 0).
        if (vs_active && !$past(vs_active)) assert (h == 8'd0);
    end
    // Non-vacuity: a field begins, adjust lines run, the cursor shows.
    always_ff @(posedge clk) if (f_past_valid && rst_n) begin
        cover (field_start);
        cover (in_adjust && ra == 5'd1);
        cover (cursor && hsync == 1'b0);
        cover (de && ma == 14'd3 && ra == 5'd1);
    end
`endif
endmodule
