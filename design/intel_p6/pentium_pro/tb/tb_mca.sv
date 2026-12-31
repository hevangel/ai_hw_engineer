// V3 16.3-16.5. Check shutdown and record priority outside the core so
// shutdown cannot be confused with a successful HLT in a software test.
module tb_mca;
    logic clk = 0, rst_n, mce, writing, commit_wr, selected, invalid;
    logic [31:0] index;
    logic [63:0] data, value;
    logic bus_error, berr, binit, watchdog_clear;
    logic [35:3] bus_error_pa;
    logic [5:0] bus_error_type;
    logic mc_valid, mc_uc, mc_pcc, mc_take, mc_pending, mc_shutdown;
    logic [2:0] mc_bank;
    logic [35:0] mc_addr;
    logic [15:0] mc_code;
    p6_mca dut (.*);
    task automatic tick;
        #1; clk = 1; #1; clk = 0; #1;
    endtask
    task automatic write_reg(input logic [31:0] regno, input logic [63:0] bits);
        index = regno; data = bits; writing = 1; #1;
        if (!selected || invalid) $fatal(1, "unexpected MSR rejection %h", index);
        commit_wr = 1; tick(); writing = 0; commit_wr = 0;
    endtask
    task automatic init;
        watchdog_clear = 0; bus_error = 0; bus_error_pa = 33'h123456789; bus_error_type = 4;
        rst_n = 0; mce = 0; mc_valid = 0; mc_take = 0; writing = 0; commit_wr = 0;
        mc_bank = 1; mc_addr = 36'h123456780; mc_code = 16'h123; mc_uc = 1; mc_pcc = 0;
        tick(); rst_n = 1;
        write_reg('h17b, '1); write_reg('h404, '1);
    endtask
    initial begin
        init();
        mc_valid = 1; tick();
        if (!mc_shutdown || mc_pending) $fatal(1, "MCE clear");
        init();
        mce = 1; mc_pcc = 1; mc_valid = 1; tick();
        index = 'h17a; #1;
        if (value != 4 || !mc_pending || mc_shutdown) $fatal(1, "corrupt context");
        mc_take = 1; mc_valid = 0; tick(); mc_take = 0;
        if (mc_pending) $fatal(1, "event not consumed");
        mc_valid = 1; mc_code = 'h456; mc_addr = 0; tick();
        index = 'h405; #1;
        if (!mc_shutdown || value != 64'hf600000000000123) $fatal(1, "nested error %h", value);
        index = 'h406; #1;
        if (value != 64'h123456780) $fatal(1, "first address lost");
        init();
        write_reg('h17b, 0);
        mc_valid = 1; tick();
        if (mc_pending || mc_shutdown) $fatal(1, "global disable");
        init();
        mce = 1;
        write_reg('h2a, 'hce);
        index = 'h400; #1;
        if (value != 'hce) $fatal(1, "MC0 alias");
        bus_error = 1; tick(); bus_error = 0;
        index = 1; #1;
        if (!mc_pending || mc_shutdown || value != 64'hb600040020200810)
            $fatal(1, "hard error status %h", value);
        index = 0; #1;
        if (value != 64'h91a2b3c48) $fatal(1, "hard error address %h", value);
        write_reg('h401, 0);
        index = 1; #1;
        if (value != 0) $fatal(1, "alias did not clear");
        init();
        mce = 1;
        write_reg('h400, 0);
        bus_error = 1; mc_valid = 1; tick();
        if (!mc_shutdown) $fatal(1, "two enabled uncorrected errors");
        index = 'h405; #1;
        if (value != 64'hb400000000000123) $fatal(1, "other event lost");
        init();
        mce = 1;
        bus_error = 1; #1;
        if (berr) $fatal(1, "disabled BERR");
        tick(); bus_error = 0;
        if (mc_pending || mc_shutdown) $fatal(1, "disabled initiator reported");
        write_reg('h401, 0);
        write_reg('h2a, 'h5e); // enable BINIT only
        repeat (320*32768-1) tick();
        if (!binit || mc_pending) $fatal(1, "watchdog carry");
        watchdog_clear = 1; #1;
        if (binit) $fatal(1, "retirement at expiry");
        tick(); watchdog_clear = 0;
        repeat (320*32768-1) tick();
        if (!binit || mc_pending || mc_shutdown) $fatal(1, "watchdog rearm");
        tick(); index = 'h401; #1;
        if (binit || !mc_pending || mc_shutdown || value != 64'hb200004040000400)
            $fatal(1, "timeout status %h", value);
        bus_error = 1; tick();
        if (value != 64'hf200044040000400) $fatal(1, "sticky watchdog %h", value);
        $display("PASS: machine-check shutdown, record priority and ROB timeout");
        $finish;
    end
endmodule
