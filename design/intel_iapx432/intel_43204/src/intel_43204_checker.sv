// Functional redundancy checking, buffer check and Test Detection of a BIU.
// Sources: 172487-001 pp.5-1, 5-6 to 5-12, 9-2, B-25; 210963-001 pp.12, 13. J numbers refer
// to spec/spec.md, K numbers to the 43205 specification. Signals are active high.
module intel_43204_checker (
    input  logic        clk,
    input  logic        init_i,
    input  logic        master_init_i,     // role from INIT
    input  logic        toggle_role_i,     // Diagnostic bit 2
    input  logic        dis_macd_i,        // Diagnostic bit 5
    input  logic        buffer_check_i,    // Device Type bit 11
    output logic        master_o,          // this component drives the shared pins

    // What this component would drive, and what is on the pins
    input  logic        mbout_i,
    input  logic [20:0] bus_out_i,         // CHK, CTL, MACD
    input  logic        rqout_i,           // these two change at the falling edge
    input  logic        nreqout_i,
    input  logic        mbout_pin_i,
    input  logic [20:0] bus_pin_i,
    input  logic        rqout_pin_i,
    input  logic        nreqout_pin_i,
    input  logic        parity_bad_i,      // of the bus pins

    output logic        bchk_o,
    input  logic        bchk_pin_i,

    output logic        err_module_o,
    output logic        err_arb_o,

    // Test Detection: the data word is on the bus in this clock
    input  logic        test_reply_i,
    output logic        test_ok_o
);

    assign master_o = master_init_i ^ toggle_role_i;

    // BCHK toggles every clock. The master drives it, and the checker gets it back through
    // the bus buffers.
    // ASSUMPTION: K43. It returns within the clock.
    always_ff @(posedge clk) bchk_o <= !init_i && !bchk_o;

    // One comparator for each signal. Test Detection inverts the internal side.
    logic [20:0] bus_diff;
    logic        mbout_diff, buffer_diff, parity_diff, rqout_diff, nreqout_diff, rq_test;
    assign bus_diff    = bus_out_i ^ {21{test_reply_i}} ^ bus_pin_i;
    assign mbout_diff  = mbout_i ^ test_reply_i ^ mbout_pin_i;
    assign buffer_diff = bchk_o ^ test_reply_i ^ bchk_pin_i;
    assign parity_diff = parity_bad_i ^ test_reply_i;
    // The arbitration pins are sampled at the falling edge.
    always_ff @(negedge clk) begin
        rqout_diff   <= rqout_i ^ test_reply_i ^ rqout_pin_i;
        nreqout_diff <= nreqout_i ^ test_reply_i ^ nreqout_pin_i;
        rq_test      <= test_reply_i;
    end

    // ASSUMPTION: K42. Only the checker reports a mismatch.
    logic checks;
    assign checks       = !master_o && !init_i;
    assign err_module_o = checks && ((!test_reply_i && ((!dis_macd_i && mbout_i && |bus_diff)
                                                        || (buffer_check_i && buffer_diff)))
                                     || (!rq_test && nreqout_diff));
    assign err_arb_o    = checks && ((!test_reply_i && mbout_diff) || (!rq_test && rqout_diff));

    // Every detector must trip.
    // ASSUMPTION: K44. The buffer check counts only if INIT enabled it.
    always_ff @(posedge clk) begin
        if (test_reply_i)
            test_ok_o <= &bus_diff && mbout_diff && parity_diff && rqout_diff && nreqout_diff
                      && (buffer_diff || !buffer_check_i);
    end

endmodule
