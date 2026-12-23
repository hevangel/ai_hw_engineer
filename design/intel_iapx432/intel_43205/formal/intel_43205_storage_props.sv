// Properties of the 43205 storage controller, by induction. Registers, requests
// and array data may change at any time.
module intel_43205_storage_props (
    input logic        clk,
    input logic        init, nominal, dis_correct, scrub_en,
    input logic        acc_req, acc_hold, op_req, op_urgent, op_clear, wb,
    input logic [2:0]  acc_kind,
    input logic [19:0] acc_addr, op_addr, slad_in,
    input logic [3:0]  acc_be,
    input logic [31:0] acc_wdata,
    input logic [5:0]  spare,
    input logic [1:0]  ram_type, partial_type
);

    localparam logic [3:0] StIdle = 0, StAddr = 1, StWait = 2, StInHi = 3, StInLo = 4,
                           StCheck = 5, StOutHi = 6, StOutLo = 7, StFinish = 8;
    localparam logic [2:0] Read = 0, Write = 1, ForceBad = 2, WriteEcc = 3, Clear = 4;

    logic [3:0]  state, timer;
    logic        from_refresh, busy;
    logic [2:0]  kind;
    logic        acc_start, acc_result, acc_done, acc_corr, acc_uncorr, fbe;
    logic        op_start, op_result, op_corr, op_uncorr, op_done;
    logic [31:0] rd_raw, rd_data;
    logic [6:0]  rd_check, syndrome;
    logic [19:0] cur_addr, slad;
    logic        slad_oe, ras, we, dein, dein_next, refresh;

    // Data does not matter to the control, so the cover traces fix it: a zero
    // word with one bit or all check bits wrong.
    logic [19:0] array_data;
`ifdef FORMAL_COVER
    logic pick;
    always @(posedge clk) if (state == StIdle) pick <= wb;
    assign array_data = (state == StInLo) ? (pick ? 20'h00100 : 20'h00006) : 20'h0;
    always @(posedge clk) assume (acc_addr == 0 && op_addr == 0 && acc_wdata == 0
                                  && spare == 6'd63 && ram_type == 0 && partial_type == 3);
`else
    assign array_data = slad_in;
`endif

    intel_43205_storage dut (
        .f_state_o(state), .f_timer_o(timer), .f_from_refresh_o(from_refresh), .f_kind_o(kind),
        .clk(clk), .init_i(init), .busy_o(busy), .partial_type_i(partial_type),
        .ram_type_i(ram_type), .nominal_speed_i(nominal), .spare_select_i(spare),
        .dis_correct_i(dis_correct), .scrub_en_i(scrub_en), .acc_req_i(acc_req),
        .acc_hold_i(acc_hold), .acc_kind_i(acc_kind), .acc_addr_i(acc_addr), .acc_be_i(acc_be),
        .acc_wdata_i(acc_wdata), .acc_start_o(acc_start), .acc_result_o(acc_result),
        .acc_done_o(acc_done), .acc_correctable_o(acc_corr), .acc_uncorrectable_o(acc_uncorr),
        .fbe_o(fbe), .rd_raw_o(rd_raw), .rd_data_o(rd_data), .rd_check_o(rd_check),
        .op_req_i(op_req), .op_urgent_i(op_urgent), .op_clear_i(op_clear), .op_addr_i(op_addr),
        .op_start_o(op_start), .op_result_o(op_result), .op_correctable_o(op_corr),
        .op_uncorrectable_o(op_uncorr), .op_writeback_i(wb), .op_done_o(op_done),
        .cur_addr_o(cur_addr), .syndrome_o(syndrome), .slad_o(slad), .slad_oe_o(slad_oe),
        .slad_i(array_data), .ras_o(ras), .we_o(we), .dein_o(dein), .dein_next_o(dein_next), .refresh_o(refresh));

    // Clocks left before idle, at most. It falls every clock from any state the
    // chip can wake up in, so no cycle and no power-up exceeds 22 clocks. The
    // refresh proof needs at most 30, and at most 40 before a timed refresh.
    logic [4:0] left;
    always @(*) begin
        case (state)
            StIdle:   left = 5'd0;
            StAddr:   left = 5'd10;
            StWait:   left = 5'd7 + {1'b0, timer};
            StInHi:   left = 5'd6;
            StInLo:   left = 5'd5;
            StCheck:  left = 5'd4;
            StOutHi:  left = 5'd3;
            StOutLo:  left = 5'd2;
            StFinish: left = 5'd1 + {1'b0, timer};
            default:  left = 5'd1;
        endcase
    end

    // Model of the operation in progress.
    logic        m_ref, m_checked, m_may_write, m_wrote;
    logic [2:0]  m_kind;
    logic [19:0] m_addr;
    logic [1:0]  low_for = 2'd2;           // clocks with RAS inactive, up to 2
    always @(posedge clk) begin
        if (op_start || acc_start) begin
            m_ref       <= op_start;
            m_kind      <= op_start ? (op_clear ? Clear : Read) : acc_kind;
            m_addr      <= op_start ? op_addr : acc_addr;
            m_checked   <= 1'b0;
            m_wrote     <= 1'b0;
            m_may_write <= op_start ? op_clear : acc_kind == Clear;
        end
        if (acc_result || op_result) begin
            m_checked <= 1'b1;
            if (m_ref) m_may_write <= wb;
            else m_may_write <= (m_kind == Write || m_kind == ForceBad || m_kind == WriteEcc)
                                && !(acc_uncorr && scrub_en);
        end
        if (we) m_wrote <= 1'b1;
        low_for <= ras ? 2'd0 : (low_for == 2'd2 ? 2'd2 : low_for + 2'd1);
    end

    logic started = 1'b0;
    always @(posedge clk) begin
        started <= 1'b1;
        assume (acc_kind <= 3'd5);
        if (started && $past(busy)) assert (left < $past(left));
        if (started) assert (dein == $past(dein_next));

        // The rest is about normal operation, after the first idle clock.
        if (!started) assume (state == StIdle && low_for == 2'd2);
        if (started) begin
            assert (state <= StFinish);
            if (busy) assert (left <= 5'd10);
            if (busy) assert (kind <= 3'd5);
            if (busy) assert (from_refresh == m_ref && kind == m_kind && cur_addr == m_addr);

            // Starts.
            if (init) assert (!op_start && !acc_start);
            assert (!(op_start && acc_start));
            if (busy) assert (!op_start && !acc_start);
            if (op_req && op_urgent && !busy && !init) assert (op_start);
            if (acc_start) assert (!acc_hold && !(op_req && op_urgent));
            if (op_start && !op_urgent) assert (!acc_req || acc_hold);

            // Storage bus.
            assert (!(slad_oe && dein));
            if (!ras) assert (!we && !dein && !slad_oe && !refresh);
            if (ras && !$past(ras)) assert (slad_oe && $past(low_for) + 2'd1 >= 2'd2);
            if (we) assert (slad_oe && $past(slad_oe) && !$past(we));
            if (ras) assert (refresh == m_ref);
            if (state == StIdle) assert (low_for >= 2'd1);
            if (state == StFinish && timer == 0) assert (!ras);
            if (ras) assert (low_for == 2'd0 || state == StAddr);

            // No write without permission, and never a second one.
            if (we) assert (m_may_write && !m_wrote);
            if (state == StOutHi || state == StOutLo) assert (m_may_write && !m_wrote);
            if (m_kind == Clear && busy) assert (m_may_write);
            if (busy && state <= StCheck && state != StAddr) assert (m_kind != Clear);
            if (busy && state <= StCheck) assert (!m_checked && !m_wrote);
            if (busy && state >= StOutHi) assert (m_checked == (m_kind != Clear));
            if (state == StFinish) assert (m_wrote == m_may_write);

            // One end for each operation, on the side that started it.
            if (acc_done || op_done) assert (busy && acc_done == !m_ref && op_done == m_ref);
            if ($past(busy) && !busy) assert ($past(acc_done || op_done));
            assert (fbe == (acc_done && m_kind == ForceBad));
        end

        cover (started && acc_done && m_kind == Write && !m_wrote);
        cover (started && op_done && m_wrote && m_checked);
        cover (started && fbe && m_wrote);
        cover (started && op_done && !m_checked);
        cover (started && acc_start && $past(op_done));
        cover (started && acc_done && !nominal && m_kind == Read);
    end

endmodule
