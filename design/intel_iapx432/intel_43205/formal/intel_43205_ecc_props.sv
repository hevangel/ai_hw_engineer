// Properties of the 43205 ECC block for all data, addresses and error patterns
// of up to two bits. The block is combinational, so one step covers everything.
module intel_43205_ecc_props (
    input logic        clk,
    input logic [31:0] data,
    input logic [19:0] addr,
    input logic [58:0] errs,           // {check, address, data} bits received wrong
    input logic        force_bad
);

    // The cover task fixes the word at zero: solvers handle wide parity badly.
    logic [31:0] d;
    logic [19:0] a;
`ifdef FORMAL_COVER
    assign d = '0;
    assign a = '0;
`else
    assign d = data;
    assign a = addr;
`endif

    logic [6:0]  check, syndrome;
    logic [31:0] out;
    logic        corr, uncorr;
    intel_43205_ecc ecc (
        .wr_data_i(d), .wr_addr_i(a), .force_bad_i(force_bad), .wr_check_o(check),
        .rd_data_i(d ^ errs[31:0]), .rd_check_i(check ^ errs[58:52]),
        .rd_addr_i(a ^ errs[51:32]), .correct_en_i(1'b1),
        .rd_data_o(out), .syndrome_o(syndrome), .correctable_o(corr), .uncorrectable_o(uncorr));

    // Exactly one, and exactly two, bits set, without a population count.
    logic one, two;
    logic [58:0] rest;
    assign rest = errs & (errs - 59'd1);
    assign one  = (errs != 0) && (rest == 0);
    assign two  = (rest != 0) && ((rest & (rest - 59'd1)) == 0);


    // Checked on a clock edge because abc rejects models without registers.
    always @(posedge clk) begin
        assert (!(corr && uncorr));
        assert ((syndrome == 0) == (!corr && !uncorr));
        if (!force_bad) begin
            if (errs == 0) assert (!corr && !uncorr && out == d);
            if (one && errs[51:32] == 0) assert (corr && out == d);
            if (one && errs[51:32] != 0) assert (uncorr && out == d);
            if (two) assert (uncorr);
        end else if (errs == 0) begin
            assert (syndrome == 7'h7F && uncorr);
        end
        // Concrete words are enough to show that each case can happen.
        cover (!force_bad && errs == 59'd1 << 5 && one && corr);
        cover (!force_bad && errs == 59'd1 << 40 && one && uncorr);
        cover (!force_bad && errs == (59'd1 << 5 | 59'd1 << 57) && two && uncorr);
        cover (force_bad && errs == 0 && uncorr);
    end

endmodule
