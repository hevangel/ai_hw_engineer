// iAPX 43205 refresh timer, scrub control and Clear Memory sweep.
// Sources: 172487-001 pp.5-10, 5-11, 7-15, 8-10, 10-1, 10-2, C-15, C-16, C-25 to C-28, C-33.
//
// The two decrementers live in registers 10 and 12; this block computes their
// next values. It asks the storage controller (a later stage) for one array
// cycle at a time and knows nothing of the cycle's timing:
//   op_req_o is held until op_start_i; op_urgent_o places it before accesses.
//   A refresh cycle returns its ECC result with op_result_i, and op_writeback_o
//   says in that clock whether to write the corrected word back.
//   op_done_i ends the cycle.
module intel_43205_refresh (
`ifdef FORMAL
    output logic        f_active_o,
    output logic        f_pending_o,
    output logic        f_clear_wait_o,
`endif
    input  logic        clk,
    input  logic        init_i,            // internal INIT

    // Registers
    input  logic [7:0]  interval_i,        // 0F
    input  logic [7:0]  count_i,           // 10
    input  logic [5:0]  array_size_i,      // 11
    input  logic [19:0] addr_i,            // 12 with its hidden upper bits
    input  logic        dis_scrub_report_i, // Diagnostic bit 4
    input  logic        dis_ecc_report_i,  // Diagnostic bit 5
    input  logic        scrub_en_i,        // Diagnostic bit 9
    input  logic        dis_refresh_i,     // Diagnostic bit 10
    input  logic        cont_refresh_i,    // Diagnostic bit 11
    input  logic        ecc_log_empty_i,
    output logic        count_we_o,
    output logic [7:0]  count_o,
    output logic        addr_we_o,
    output logic [19:0] addr_o,

    // Clear Memory
    input  logic        clear_start_i,     // one clock, after the acknowledge
    output logic        clear_busy_o,

    // Storage controller
    output logic        op_req_o,
    output logic        op_urgent_o,
    output logic        op_clear_o,        // 1 write a zero word, 0 refresh
    output logic [19:0] op_addr_o,         // stays valid until op_done_i
    input  logic        op_start_i,
    input  logic        op_result_i,
    input  logic        op_correctable_i,
    input  logic        op_uncorrectable_i,
    output logic        op_writeback_o,
    input  logic        op_done_i,

    // A scrub error to log (register block) and to report (a later stage)
    output logic        scrub_error_o,
    output logic        scrub_report_o
);

    logic        pending;                  // the interval has run out
    logic        active;                   // a cycle of this block is running
    logic        active_clear;
    logic [19:0] active_addr;
    logic        clear_wait;               // Clear Memory starts after this cycle
    logic        clearing;
    logic        clear_load;
    logic        expire;
    logic [19:0] addr_top;

    assign addr_top = {array_size_i, 14'h3FFF};

    // Refresh interval decrementer. It reloads instead of reaching zero, so
    // the period equals the interval: 77 clocks (p.C-25).
    // ASSUMPTION: K20. An interval of 0 therefore acts as 256.
    assign expire     = !init_i && count_i == 8'd1;
    assign count_we_o = !init_i;
    assign count_o    = (clear_load || expire) ? interval_i : count_i - 8'd1;

    // Clear Memory loads both decrementers (p.C-33), once a running cycle ends.
    assign clear_load   = !init_i && (clear_start_i || clear_wait) && !active;
    assign clear_busy_o = clear_wait || clearing;

    // Refresh address decrementer. ASSUMPTION: K21. Address 0 is used before
    // the reload, so that size + 1 full regions are covered (p.C-27).
    assign addr_we_o = clear_load || (active && op_done_i && !init_i);
    assign addr_o    = (clear_load || addr_i == 20'd0) ? addr_top : addr_i - 20'd1;

    // Order: timed refresh, then accesses, then continuous refresh (p.C-16).
    // ASSUMPTION: K24. No refresh runs during Clear Memory, because the sweep
    // reaches every row; its cycles must refresh all banks.
    always_comb begin
        op_req_o    = 1'b0;
        op_urgent_o = 1'b0;
        op_clear_o  = active ? active_clear : clearing;
        op_addr_o   = active ? active_addr : addr_i;
        if (!init_i && !active && !clear_start_i && !clear_wait) begin
            if (clearing) begin
                op_req_o    = 1'b1;
                op_urgent_o = 1'b1;
            end else if (!dis_refresh_i) begin
                op_req_o    = pending || cont_refresh_i;
                op_urgent_o = pending;
            end
        end
    end

    // Every refresh checks one word. ASSUMPTION: K23. The check does not depend
    // on Enable Scrubbing, which only allows the correction (p.10-2). Disable
    // ECC correction applies to accesses, not to scrubbing.
    logic result, bad;
    assign result         = active && !active_clear && op_result_i && !init_i;
    assign bad            = op_correctable_i || op_uncorrectable_i;
    assign op_writeback_o = result && op_correctable_i && scrub_en_i;
    assign scrub_error_o  = result && bad;
    // Reported only if the array error log is empty (pp.5-11, 7-15).
    assign scrub_report_o = scrub_error_o && ecc_log_empty_i && !dis_scrub_report_i
                          && !dis_ecc_report_i;

    always_ff @(posedge clk) begin
        if (init_i) begin
            pending    <= 1'b0;
            active     <= 1'b0;
            clear_wait <= 1'b0;
            clearing   <= 1'b0;
        end else begin
            if (op_req_o && op_start_i) begin
                active       <= 1'b1;
                active_clear <= clearing;
                active_addr  <= addr_i;
            end else if (op_done_i) begin
                active <= 1'b0;
            end

            // ASSUMPTION: K22. One request is remembered. Disabling refresh
            // drops it, and the sweep replaces it.
            if (dis_refresh_i || clearing || clear_load) pending <= 1'b0;
            else if (expire) pending <= 1'b1;
            else if (op_req_o && op_start_i) pending <= 1'b0;

            if (clear_load) begin
                clear_wait <= 1'b0;
                clearing   <= 1'b1;
            end else if (clear_start_i) begin
                clear_wait <= 1'b1;
            end else if (clearing && active && op_done_i && active_addr == 20'd0) begin
                clearing <= 1'b0;
            end
        end
    end

`ifdef FORMAL
    assign f_active_o     = active;
    assign f_pending_o    = pending;
    assign f_clear_wait_o = clear_wait;
`endif

endmodule
