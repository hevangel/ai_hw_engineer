// Properties of the 43204 register block. The solver starts from any state, so each step
// property holds for every reachable state and all inputs.
module intel_43204_regs_props (
    input logic        clk,
    input logic        init, macd_perr, req, write, own,
    input logic [15:0] acd, macd, wdata,
    input logic [4:0]  addr,
    input logic [1:0]  be,
    input logic        log_valid, log_perm, divorce, module_off, bs_we, bad_access, merl_sent, prq,
    input logic [3:0]  log_type, bs,
    input logic [2:0]  log_bus, ipc_set, ipc_clear,
    input logic [5:0]  log_module,
    input logic [7:0]  tmsb
);

    logic        init_int, cmd, send, master, bchk, red, married, shadow, noretry, off;
    logic [15:0] rdata, test_data;
    logic [12:0] log_last;
    logic [5:0]  module_id, logical, spouse;
    logic [2:0]  bus_id, ipc, mask;
    logic [3:0]  bstate;
    logic [6:0]  diag;
    logic [7:0]  tdur, mstart, mend, pid;

    intel_43204_regs dut (
        .clk(clk), .init_i(init), .acd_i(acd), .macd_i(macd), .macd_parity_err_i(macd_perr),
        .init_o(init_int), .req_i(req), .write_i(write), .own_i(own), .addr_i(addr), .be_i(be),
        .wdata_i(wdata), .rdata_o(rdata), .cmd_valid_o(cmd), .ipc_send_o(send),
        .log_valid_i(log_valid), .log_type_i(log_type), .log_bus_i(log_bus),
        .log_module_i(log_module), .log_permanent_i(log_perm), .divorce_i(divorce),
        .module_off_i(module_off), .bus_state_we_i(bs_we), .bus_state_i(bs),
        .bad_access_i(bad_access), .ipc_set_i(ipc_set), .ipc_clear_i(ipc_clear),
        .merl_sent_i(merl_sent), .prq_i(prq), .timeout_msb_i(tmsb), .log_last_o(log_last),
        .master_o(master), .bchk_enable_o(bchk), .redundant_o(red), .module_id_o(module_id),
        .bus_id_o(bus_id), .logical_id_o(logical), .spouse_id_o(spouse), .married_o(married),
        .shadow_o(shadow), .dis_retry_o(noretry), .bus_state_o(bstate), .disable_o(off),
        .diagnostic_o(diag), .timeout_duration_o(tdur), .mem_start_o(mstart), .mem_end_o(mend),
        .processor_id_o(pid), .test_data_o(test_data), .ipc_o(ipc), .mask_o(mask));

    logic started = 1'b0;

    always @(posedge clk) begin
        started <= 1'b1;

        // Reserved bits and registers read as zero (p.B-1).
        if (addr == 5'h03 || (addr >= 5'h0E && addr <= 5'h19) || addr >= 5'h1C) assert (rdata == 0);
        if (addr == 5'h01) assert (rdata[15:13] == 0 && rdata[7:6] == 0 && rdata[3:0] == 4'b1001);
        if (addr == 5'h02) assert (rdata[15:11] == 0 && rdata[7:6] == 0);
        if (addr == 5'h04 || addr == 5'h05) assert (rdata[15:6] == 0);
        if (addr == 5'h06 || addr == 5'h0A) assert (rdata[15:8] == 0);
        if (addr == 5'h07) assert (rdata[15:7] == 0);
        if (addr == 5'h0C || addr == 5'h0D) assert (rdata[15:3] == 0);
        if (addr == 5'h1A) assert (rdata[15:2] == 0);
        if (init_int) assert (!cmd && !send);
        assert (!(cmd && send));

        if (started) begin
            // Identity changes only in INIT, and bad parity can only be left through INIT.
            if (!$past(init)) begin
                assert (module_id == $past(module_id) && bus_id == $past(bus_id)
                        && master == $past(master) && bchk == $past(bchk) && red == $past(red));
                if ($past(init_int)) assert (init_int && off && !married && ipc == 0);
            end
            // A node with a wrong module ID never leaves INIT.
            if ($past(init) && (^{$past(acd[13:8]), $past(acd[1])})) assert (init_int);
            if (!$past(init_int)) begin
                // The bus state changes only by hardware or by a write to State.
                if (!$past(bs_we) && !$past(req && write && addr == 5'h06 && be[0]))
                    assert (bstate == $past(bstate));
                if ($past(bs_we)) assert (bstate == $past(bs));
                // A failed module or spouse always takes effect.
                if ($past(module_off)) assert (off);
                if ($past(divorce)) assert (!married);
                if ($past(bad_access)) assert (diag[6]);
                // No message is lost, and only a read by the processor removes one.
                assert ((ipc & {!$past(diag[1]), 2'b11} & $past(ipc_set))
                        == ($past(ipc_set) & {!$past(diag[1]), 2'b11}));
                assert (($past(ipc) & ~$past(ipc_clear) & ~ipc) == 0);
                if (!$past(log_valid)) assert (log_last == $past(log_last));
            end
        end

        cover (started && $past(init_int) && !init && init_int);
        cover (started && !$past(init_int) && $past(bs_we && req && write && addr == 5'h06));
        cover (started && !$past(init_int) && $past(ipc_set[2] && ipc_clear[2]) && ipc[2]);
        cover (cmd && !write);
        cover (cmd && write);
        cover (send);
    end

endmodule
