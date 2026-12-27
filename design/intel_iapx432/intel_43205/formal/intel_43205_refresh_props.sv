// Properties of the 43205 refresh block, by induction from any state.
// Registers 0F, 10 and 12 are modelled here. Software may write register 12 and
// change the control bits at any time.
module intel_43205_refresh_props (
    input logic       clk,
    input logic       init,
    input logic [5:0] size,
    input logic       sw_write,            // software writes register 12
    input logic [19:0] sw_addr,
    input logic       dis_scrub, dis_ecc, scrub_en, dis_refresh, cont, log_empty,
    input logic       clear_start, op_start, op_result, op_corr, op_uncorr, op_done
);

    localparam logic [7:0] Interval = 8'd77;
    // The storage controller must start a timed refresh within MaxWait clocks
    // and end any cycle within MaxRun.
    localparam logic [7:0] MaxWait = 8'd40;
    localparam logic [7:0] MaxRun  = 8'd30;

`ifdef FORMAL_COVER
    logic [7:0]  count = 8'd4;         // so that the timer runs out soon
`else
    logic [7:0]  count = Interval;
`endif
    logic [7:0]  count_n;
    logic [19:0] addr, addr_n, op_addr;
    logic        count_we, addr_we, busy, req, urgent, clear, wb, error, report;

    logic active, pending, clear_wait, expire;
    assign expire = !init && count == 8'd1;

    intel_43205_refresh dut (
        .f_active_o(active), .f_pending_o(pending), .f_clear_wait_o(clear_wait),
        .clk(clk), .init_i(init), .interval_i(Interval), .count_i(count), .array_size_i(size),
        .addr_i(addr), .dis_scrub_report_i(dis_scrub), .dis_ecc_report_i(dis_ecc),
        .scrub_en_i(scrub_en), .dis_refresh_i(dis_refresh), .cont_refresh_i(cont),
        .ecc_log_empty_i(log_empty), .count_we_o(count_we), .count_o(count_n),
        .addr_we_o(addr_we), .addr_o(addr_n), .clear_start_i(clear_start), .clear_busy_o(busy),
        .op_req_o(req), .op_urgent_o(urgent), .op_clear_o(clear), .op_addr_o(op_addr),
        .op_start_i(op_start), .op_result_i(op_result), .op_correctable_i(op_corr),
        .op_uncorrectable_i(op_uncorr), .op_writeback_o(wb), .op_done_i(op_done),
        .scrub_error_o(error), .scrub_report_o(report));

    always @(posedge clk) begin
        if (count_we) count <= count_n;
        if (sw_write) addr <= sw_addr;
        else if (addr_we) addr <= addr_n;
    end

    // Storage controller: start only on request, one cycle at a time.
    logic       running = 1'b0;
    logic [7:0] wait_age = 8'd0, run_age = 8'd0;
    always @(posedge clk) begin
        assume (!op_start || req);
        assume (!op_done || running);
        assume (!op_result || running);
        assume (!(op_corr && op_uncorr));
        assume (wait_age <= MaxWait && run_age <= MaxRun);
        if (init) running <= 1'b0;
        else if (op_start) running <= 1'b1;
        else if (op_done) running <= 1'b0;
        wait_age <= (init || !(req && urgent) || op_start) ? 8'd0 : wait_age + 8'd1;
        run_age  <= (init || !running || op_done) ? 8'd0 : run_age + 8'd1;
    end

    logic [19:0] started_addr;
    always @(posedge clk) if (op_start) started_addr <= addr;

    logic       started = 1'b0;
    logic [7:0] since;                     // clocks since the timer last ran out
    assign since = Interval - count;

    always @(posedge clk) begin
        started <= 1'b1;
        assume (started || init);

        if (started) begin
            assert (running == active);
            assert (!running || op_addr == started_addr);
            assert (count >= 8'd1 && count <= Interval);
            assert (!(req && running));

            // A timed refresh is never still waiting when the next one is due.
            if (pending && running) assert (since <= run_age);
            if (pending && !running) assert (since <= MaxRun + 8'd1 + wait_age);
            assert (!(expire && pending));
            // Each time the timer runs out, a request follows.
            if ($past(expire && !busy && !clear_start && !dis_refresh)) assert (pending);
            // Clear Memory loads the timer before its first cycle.
            if ($past(!init && (clear_start || clear_wait) && !running)) assert (count == Interval);

            // An urgent refresh is not withdrawn, except for the stated reasons.
            if (!init && $past(!init && req && urgent && !op_start && !dis_refresh && !clear_start)
                && !dis_refresh && !clear_start) assert (req && urgent);
            // Disabled means no refresh of either kind.
            if (dis_refresh && req) assert (clear);

            // The address and kind of a cycle hold until it ends.
            if ($past(!init && running && !op_done))
                assert (op_addr == $past(op_addr) && clear == $past(clear));
            // Each cycle moves the address by one, or reloads it after 0.
            if ($past(!init && running && op_done && !clear_start && !sw_write) && !$past(clear_wait))
                assert (addr == ($past(addr) == 0 ? {$past(size), 14'h3FFF} : $past(addr) - 20'd1));

            // Correction only of correctable words, only with scrubbing enabled.
            if (wb) assert (op_corr && scrub_en && !clear);
            if (report) assert (error && log_empty && !dis_scrub && !dis_ecc);
            if (clear) assert (!error);
            // Clear Memory always begins; the block is busy until the end.
            if ($past(!init && clear_start)) assert (busy);
        end

        cover (started && pending && running);
        cover (started && !init && req && !urgent);
        cover (started && !init && req && clear && $past(running));
        cover (started && wb && report);
        cover (started && expire && $past(running));
    end

endmodule
