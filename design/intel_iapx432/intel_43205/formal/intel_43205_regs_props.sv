// Properties of the 43205 register block. The solver starts from any state, so
// each step property holds for every reachable state and all inputs.
module intel_43205_regs_props (
    input logic        clk,
    input logic        init, d1, d2, macd_perr, req, write,
    input logic [15:0] macd, wdata,
    input logic [19:0] slad, ecc_addr, ra,
    input logic [4:0]  addr,
    input logic [1:0]  be,
    input logic        log_valid, log_perm, ecc_valid, ecc_uncorr, ecc_scrub, fbe,
    input logic [3:0]  log_type, bs,
    input logic [2:0]  log_bus,
    input logic [5:0]  log_module,
    input logic [6:0]  ecc_syn,
    input logic        toggle, divorce, module_off, bs_we, rc_we, ra_we,
    input logic [7:0]  rc, tmsb
);

    logic        init_int, cmd;
    logic [15:0] rdata, dtype;
    logic [5:0]  module_id, spouse, spare, size;
    logic [2:0]  bus_id;
    logic        married, shadow, men, four, stage, warm, empty;
    logic [3:0]  bstate;
    logic [13:0] diag;
    logic [7:0]  tdur, mstart, mend, rint, rcnt;
    logic [19:0] aaddr, raddr;

    logic [12:0] log_last;
    intel_43205_regs dut (
        .log_last_o(log_last),
        .clk(clk), .init_i(init), .init_d1_i(d1), .init_d2_i(d2), .macd_i(macd), .slad_i(slad),
        .macd_parity_err_i(macd_perr), .init_o(init_int),
        .req_i(req), .write_i(write), .addr_i(addr), .be_i(be), .wdata_i(wdata),
        .rdata_o(rdata), .cmd_valid_o(cmd),
        .log_valid_i(log_valid), .log_type_i(log_type), .log_bus_i(log_bus),
        .log_module_i(log_module), .log_permanent_i(log_perm),
        .ecc_valid_i(ecc_valid), .ecc_uncorr_i(ecc_uncorr), .ecc_scrub_i(ecc_scrub),
        .ecc_addr_i(ecc_addr), .ecc_syndrome_i(ecc_syn), .fbe_i(fbe),
        .toggle_bus_i(toggle), .divorce_i(divorce), .module_off_i(module_off),
        .bus_state_we_i(bs_we), .bus_state_i(bs),
        .refresh_count_we_i(rc_we), .refresh_count_i(rc),
        .refresh_addr_we_i(ra_we), .refresh_addr_i(ra), .timeout_msb_i(tmsb),
        .device_type_o(dtype), .module_id_o(module_id), .bus_id_o(bus_id), .spouse_id_o(spouse),
        .married_o(married), .shadow_o(shadow), .bus_state_o(bstate), .mem_enabled_o(men),
        .four_way_o(four), .force_staging_o(stage), .warm_start_o(warm),
        .diagnostic_o(diag), .timeout_duration_o(tdur), .mem_start_o(mstart),
        .mem_end_o(mend), .spare_select_o(spare), .array_addr_o(aaddr),
        .ecc_log_empty_o(empty), .refresh_interval_o(rint), .refresh_count_o(rcnt),
        .array_size_o(size), .refresh_addr_o(raddr));

    logic started = 1'b0;

    always @(posedge clk) begin
        started <= 1'b1;

        // Reserved bits and registers read as zero (p.C-1).
        if (addr == 5'h03 || addr == 5'h04 || addr >= 5'h13) assert (rdata == 0);
        if (addr == 5'h02) assert (rdata[15:11] == 0 && !rdata[7]);
        if (addr == 5'h06) assert (rdata[15:11] == 0 && !rdata[2]);
        if (addr == 5'h07 || addr == 5'h11 || addr == 5'h12) assert (rdata[15:14] == 0);
        if (init_int) assert (!cmd);

        if (started) begin
            // Identity changes only in INIT, or by Toggle in one bit.
            if (!$past(init)) begin
                assert (dtype == $past(dtype) && module_id == $past(module_id));
                assert (bus_id[2] == $past(bus_id[2]) && bus_id[0] == $past(bus_id[0]));
                if (!$past(toggle)) assert (bus_id == $past(bus_id));
                // Bad parity can only be left through INIT.
                if ($past(init_int)) assert (init_int);
                if ($past(init_int)) assert (!men && !married && bstate == $past(bstate));
            end
            // Software cannot change the bus state unless Diagnostic bit 12 is set.
            if (!$past(init_int) && !$past(diag[12]) && !$past(bs_we))
                assert (bstate == $past(bstate));
            // A failed module or spouse always takes effect.
            if ($past(module_off)) assert (!men);
            if ($past(divorce)) assert (!married);
            // Nothing in the array error state moves on a warm start.
            if ($past(init_int) && !($past(init && d1) && !$past(macd[11])))
                assert (spare == $past(spare) && empty == $past(empty)
                        && raddr == $past(raddr) && rcnt == $past(rcnt));
            if ($past(init && d1) && !$past(macd[11]))
                assert (spare == 6'd63 && empty && raddr == {$past(slad[14:9]), 14'h3FFF});
            // The first error stays in the log until software clears a flag.
            if (!$past(empty) && !$past(init) && !$past(req && write)) assert (!empty);
            if ($past(addr) == 5'h0D && addr == 5'h0D && !$past(empty) && !$past(req)
                && !$past(init)) assert (rdata == $past(rdata));
            // An error is never lost, whatever software writes in that clock.
            if (!$past(init_int) && $past(ecc_valid) && !$past(ecc_scrub)) assert (!empty);
        end

        cover (started && $past(init_int) && !init && init_int);
        cover (started && !init_int && $past(ecc_valid && req && write && addr == 5'h0E) && !empty);
        cover (started && !$past(init_int) && bstate != $past(bstate) && !$past(bs_we));
        cover (started && !$past(init_int) && bus_id != $past(bus_id));
        cover (cmd && !write);
        cover (cmd && write);
    end

endmodule
