// iAPX 43205 functional redundancy checking, buffer check and Test Detection.
// Sources: 172487-001 pp.5-1, 5-6 to 5-12, C-15, C-16, C-35, D-4; 210963-001 pp.17, 18.
// Signals are active high.
module intel_43205_checker (
    input  logic        clk,
    input  logic        init_i,
    input  logic        init_pin_i,
    input  logic        master_pin_i,      // BCHKIN/M during INIT
    input  logic        toggle_role_i,     // Diagnostic bit 2
    input  logic        dis_macd_i,        // Diagnostic bit 6
    input  logic        dis_slad_i,        // Diagnostic bit 7
    input  logic        buffer_check_i,    // Device Type bit 10 (SLAD15 at INIT)
    input  logic        failed_i,          // this module has failed for good
    output logic        master_o,          // this component drives the shared pins

    // What this component would drive, and what is on the pins
    input  logic        mbout_i,
    input  logic [20:0] bus_out_i,         // CHK, CTL, MACD
    input  logic        slad_oe_i,
    input  logic [19:0] slad_out_i,
    input  logic [3:0]  array_out_i,       // RAS, WE, DEIN, REFRESH
    input  logic        mbout_pin_i,
    input  logic [20:0] bus_pin_i,
    input  logic [19:0] slad_pin_i,
    input  logic [3:0]  array_pin_i,
    input  logic        parity_bad_i,      // of the bus pins

    output logic        bchk_o,
    input  logic        bchkin_i,

    output logic        err_mbout_o,
    output logic        err_macd_o,        // buffer check too
    output logic        err_array_o,

    // Test Detection
    input  logic        test_begin_i,
    input  logic        test_run_i,
    input  logic        test_reply_i,
    output logic        bussel_invert_o,
    output logic        test_ok_o
);

    // ASSUMPTION: K41. The role pin counts as sampled at the end of INIT.
    logic master_init;
    always_ff @(posedge clk) if (init_pin_i) master_init <= master_pin_i;
    assign master_o = master_init ^ toggle_role_i;

    // One comparator for each signal. Test Detection inverts the internal side.
    logic        array_ran;                // the address clock has passed
    logic        test_addr, test_data;
    logic [1:0]  test_time;
    logic [20:0] bus_diff;
    logic [19:0] slad_diff;
    logic [3:0]  array_diff;
    logic        mbout_diff, parity_diff, buffer_diff;
    assign test_addr   = test_run_i && slad_oe_i && array_out_i[3] && !array_ran;
    assign test_data   = test_run_i && array_out_i[1];
    assign bus_diff    = bus_out_i ^ {21{test_reply_i}} ^ bus_pin_i;
    assign slad_diff   = slad_out_i ^ {20{test_addr}} ^ slad_pin_i;
    assign array_diff  = array_out_i ^ {4{test_addr || test_data}} ^ array_pin_i;
    assign mbout_diff  = mbout_i ^ test_reply_i ^ mbout_pin_i;
    assign parity_diff = parity_bad_i ^ test_reply_i;
    assign buffer_diff = bchk_o ^ bchkin_i;

    // ASSUMPTION: K42. Only the checker reports a mismatch; a master would compare
    // its own pins with themselves.
    assign err_mbout_o = !master_o && !init_i && mbout_diff && !test_reply_i;
    assign err_macd_o  = (!master_o && !init_i && !dis_macd_i && mbout_i && |bus_diff
                          && !test_reply_i)
                       || (buffer_check_i && !init_i && !failed_i && buffer_diff
                           && !bussel_invert_run);
    assign err_array_o = !master_o && !init_i && !dis_slad_i
                       && ((slad_oe_i && |slad_diff && !test_addr)
                           || (|array_diff && !test_addr && !test_data));

    // BCHK toggles every clock and returns through every bus buffer.
    // ASSUMPTION: K43. It returns within the clock.
    always_ff @(posedge clk) bchk_o <= !init_i && !bchk_o;

    // The checker inverts BUSSEL for two clocks; the outside logic must then break
    // the BCHK loop of both components (p.5-12).
    logic bussel_invert_run;
    assign bussel_invert_run = test_run_i && test_time < 2'd2;
    assign bussel_invert_o   = bussel_invert_run && !master_o;

    // Every detector must trip (pp.5-12, C-35).
    // ASSUMPTION: K44. The buffer check counts only if INIT enabled it, or a board
    // without its logic could never pass.
    logic slad_ok, array_ok_addr, array_ok_data, buffer_ok, reply_ok;
    always_ff @(posedge clk) begin
        if (test_begin_i) begin
            {slad_ok, array_ok_addr, array_ok_data, reply_ok} <= 4'b0;
            buffer_ok <= !buffer_check_i;
            array_ran <= 1'b0;
            test_time <= 2'd0;
        end else begin
            if (test_addr) begin
                array_ran     <= 1'b1;
                slad_ok       <= &slad_diff;
                array_ok_addr <= &array_diff;
            end
            if (test_data && &array_diff) array_ok_data <= 1'b1;
            if (test_run_i && test_time != 2'd3) test_time <= test_time + 2'd1;
            if (bussel_invert_run && buffer_diff) buffer_ok <= 1'b1;
            if (test_reply_i) reply_ok <= &bus_diff && mbout_diff && parity_diff;
        end
    end
    assign test_ok_o = slad_ok && array_ok_addr && array_ok_data && buffer_ok && reply_ok;

endmodule
