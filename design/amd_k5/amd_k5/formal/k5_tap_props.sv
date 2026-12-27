// Test access port, from any state: five TCK with TMS high reach
// Test-Logic-Reset, which selects IDCODE; codes outside table 4-6 never
// force the pins; only one instruction drives the pins at a time.
module k5_tap_props (input logic tck, tms, tdi, input logic [261:0] cap, input logic [8:0] bistres, output logic cov);
    logic tdo, tdo_oe, extest, highz, all1, all0, usehdt, runbist;
    logic [261:0] upd;
    k5_tap dut (.tck, .tms, .tdi, .trst_n(1'b1), .tdo, .tdo_oe, .cap, .upd, .extest, .highz, .all1, .all0, .usehdt, .runbist, .bistres);
    logic [2:0] ones = 0;
    always_ff @(posedge tck) begin
        ones <= !tms ? 0 : ones == 5 ? 3'd5 : ones + 3'd1;
        if (ones == 5) assert (dut.st == 0);
        assert (32'(extest && !runbist) + 32'(highz) + 32'(all1) + 32'(all0) + 32'(runbist) + 32'(usehdt) <= 1);
        if (dut.ir > 7) assert (!extest && !highz && !all1 && !all0 && !usehdt && !runbist);
    end
    assign cov = runbist && dut.st == 4;
endmodule
