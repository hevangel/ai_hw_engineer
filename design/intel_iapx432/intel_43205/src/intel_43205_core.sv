// iAPX 43205 without its pads: all blocks connected to each other. Signals are
// active high. Shared pins appear as a value to drive and a value read back; only the
// master of a master/checker pair drives them (master_o).
module intel_43205_core (
    input  logic        clk,
    input  logic        init_i,
    input  logic        init_d1_i,         // INIT parameter phases (p.D-4)
    input  logic        init_d2_i,

    // Memory bus
    input  logic [15:0] macd_i,
    input  logic [2:0]  ctl_i,
    input  logic [1:0]  chk_i,
    input  logic        rq_i,
    input  logic        cont_i,
    output logic [15:0] macd_o,
    output logic [2:0]  ctl_o,
    output logic [1:0]  chk_o,
    output logic        mbout_o,

    // Storage bus
    input  logic [19:0] slad_i,
    output logic [19:0] slad_o,
    output logic        slad_oe_o,
    output logic        ras_o,
    output logic        we_o,
    output logic        dein_o,
    output logic        dein_next_o,       // dein_o of the next clock
    output logic        refresh_o,

    // Error reporting, pin selection and checking
    input  logic [1:0]  berl_i,
    output logic        berlout_o,
    output logic        bussel_o,
    output logic        bchk_o,
    input  logic        bchkin_i,          // master (1) or checker (0) during INIT
    output logic        master_o,
    input  logic        mbout_i,
    input  logic        ras_i,
    input  logic        we_i,
    input  logic        dein_i,
    input  logic        refresh_i
);

    logic        init, init_pin, storage_busy, parity_bad;
    logic [15:0] device_type;
    logic [5:0]  module_id, spare_select, array_size;
    logic [2:0]  bus_id;
    logic [3:0]  bus_state;
    logic        mem_enabled, force_staging, ecc_log_empty;
    logic [13:0] diagnostic;
    logic [7:0]  timeout_duration, timeout_msb, mem_start, mem_end, interval, count, count_next;
    logic [19:0] array_addr, refresh_addr, refresh_addr_next;
    logic        count_we, refresh_addr_we;

    logic        reg_req, reg_write, cmd_valid;
    logic [4:0]  reg_addr;
    logic [1:0]  reg_be;
    logic [15:0] reg_wdata, reg_rdata;
    logic        cmd_busy, cmd_reply_valid, cmd_reply_taken;
    logic [15:0] cmd_reply_data;

    logic        bus_acc_req, cmd_acc_req, acc_req, acc_start, acc_result, acc_done;
    logic [2:0]  bus_acc_kind, cmd_acc_kind, acc_kind;
    logic [19:0] bus_acc_addr, acc_addr, cur_addr;
    logic [3:0]  bus_acc_be, cmd_acc_be, acc_be;
    logic [31:0] bus_acc_wdata, cmd_acc_wdata, acc_wdata, rd_raw, rd_data;
    logic [6:0]  rd_check, syndrome;
    logic        acc_correctable, acc_uncorrectable, fbe;

    logic        op_req, op_urgent, op_clear, op_start, op_result, op_correctable,
                 op_uncorrectable, op_writeback, op_done, scrub_error, clear_start, clear_busy;
    logic [19:0] op_addr;

    logic        log_valid, log_permanent, toggle_bus, divorce, module_off, bus_state_we;
    logic [3:0]  log_type, bus_state_next;
    logic [2:0]  log_bus;
    logic [5:0]  log_module, spouse_id;
    logic [12:0] log_last;
    logic        married, shadow, four_way, on_backup, module_failed;
    logic        stop, quiet, timed, window, timer_end, staging;
    logic        reg_final, reg_final_write, reg_final_data0, answered;
    logic [4:0]  reg_final_addr;
    logic        test_begin, test_run, test_reply, test_ok, bussel_invert;
    logic        parity_err, scrub_report, err_mbout, err_macd, err_array;

    // INIT waits for a running storage cycle to end (p.C-25).
    always_ff @(posedge clk) init_pin <= init_i && (init_pin || !storage_busy);

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43205_regs u_regs (
        .clk(clk), .init_i(init_pin), .init_d1_i(init_d1_i), .init_d2_i(init_d2_i),
        .macd_i(macd_i), .slad_i(slad_i), .macd_parity_err_i(parity_bad), .init_o(init),
        .req_i(reg_req), .write_i(reg_write), .addr_i(reg_addr), .be_i(reg_be),
        .wdata_i(reg_wdata), .rdata_o(reg_rdata), .cmd_valid_o(cmd_valid),
        .log_valid_i(log_valid), .log_type_i(log_type), .log_bus_i(log_bus),
        .log_module_i(log_module), .log_permanent_i(log_permanent), .log_last_o(log_last),
        .ecc_valid_i(scrub_error || acc_correctable || acc_uncorrectable),
        .ecc_uncorr_i(op_uncorrectable || acc_uncorrectable), .ecc_scrub_i(scrub_error),
        .ecc_addr_i(cur_addr), .ecc_syndrome_i(syndrome), .fbe_i(fbe),
        .toggle_bus_i(toggle_bus), .divorce_i(divorce), .module_off_i(module_off),
        .bus_state_we_i(bus_state_we), .bus_state_i(bus_state_next),
        .refresh_count_we_i(count_we), .refresh_count_i(count_next),
        .refresh_addr_we_i(refresh_addr_we), .refresh_addr_i(refresh_addr_next),
        .timeout_msb_i(timeout_msb),
        .device_type_o(device_type), .module_id_o(module_id), .bus_id_o(bus_id), .spouse_id_o(spouse_id),
        .married_o(married), .shadow_o(shadow), .bus_state_o(bus_state), .mem_enabled_o(mem_enabled),
        .four_way_o(four_way), .force_staging_o(force_staging), .warm_start_o(),
        .diagnostic_o(diagnostic), .timeout_duration_o(timeout_duration),
        .mem_start_o(mem_start), .mem_end_o(mem_end), .spare_select_o(spare_select),
        .array_addr_o(array_addr), .ecc_log_empty_o(ecc_log_empty),
        .refresh_interval_o(interval), .refresh_count_o(count), .array_size_o(array_size),
        .refresh_addr_o(refresh_addr));
    /* verilator lint_on PINCONNECTEMPTY */

    // Data is staged throughout the permanent error window (pp.8-5, 8-10).
    assign staging = force_staging || window;

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43205_bus u_bus (
        .clk(clk), .init_i(init), .stop_i(stop), .quiet_i(quiet), .timed_i(timed),
        .timer_end_o(timer_end), .married_i(married), .shadow_i(shadow),
        .reg_final_o(reg_final), .reg_final_write_o(reg_final_write),
        .reg_final_addr_o(reg_final_addr), .reg_final_data0_o(reg_final_data0),
        .test_reply_o(test_reply), .answered_o(answered), .macd_i(macd_i), .ctl_i(ctl_i), .chk_i(chk_i), .rq_i(rq_i),
        .cont_i(cont_i), .macd_o(macd_o), .ctl_o(ctl_o), .chk_o(chk_o), .mbout_o(mbout_o),
        .parity_bad_o(parity_bad), .parity_err_o(parity_err), .module_id_i(module_id),
        .bus_id_i(bus_id), .mem_on_i(mem_enabled && bus_state != 4'd0),
        .mem_start_i(mem_start), .mem_end_i(mem_end), .dis_parity_i(diagnostic[0]),
        .staging_i(staging), .timeout_duration_i(timeout_duration),
        .timeout_msb_o(timeout_msb), .reg_req_o(reg_req), .reg_write_o(reg_write),
        .reg_addr_o(reg_addr), .reg_be_o(reg_be), .reg_wdata_o(reg_wdata),
        .reg_rdata_i(reg_rdata), .cmd_busy_i(cmd_busy), .cmd_reply_valid_i(cmd_reply_valid),
        .cmd_reply_data_i(cmd_reply_data), .cmd_reply_taken_o(cmd_reply_taken),
        .acc_req_o(bus_acc_req), .acc_kind_o(bus_acc_kind), .acc_addr_o(bus_acc_addr),
        .acc_be_o(bus_acc_be), .acc_wdata_o(bus_acc_wdata), .acc_start_i(acc_start),
        .acc_result_i(acc_result), .acc_done_i(acc_done), .rd_raw_i(rd_raw), .rd_data_i(rd_data),
        .locked_o());
    /* verilator lint_on PINCONNECTEMPTY */

    intel_43205_array_cmd u_cmd (
        .clk(clk), .init_i(init), .cmd_valid_i(cmd_valid), .cmd_write_i(reg_write),
        .cmd_addr_i(reg_addr), .cmd_be_i(reg_be), .cmd_wdata_i(reg_wdata), .busy_o(cmd_busy),
        .reply_valid_o(cmd_reply_valid), .reply_data_o(cmd_reply_data),
        .reply_taken_i(cmd_reply_taken), .clear_start_o(clear_start), .test_begin_o(test_begin),
        .test_run_o(test_run), .acc_req_o(cmd_acc_req),
        .acc_kind_o(cmd_acc_kind), .acc_be_o(cmd_acc_be), .acc_wdata_o(cmd_acc_wdata),
        .acc_start_i(acc_start), .acc_result_i(acc_result), .acc_done_i(acc_done),
        .rd_raw_i(rd_raw), .rd_check_i(rd_check));

    // The bus side runs one request at a time, so the two never ask together.
    assign acc_req   = bus_acc_req || cmd_acc_req;
    assign acc_kind  = cmd_busy ? cmd_acc_kind : bus_acc_kind;
    assign acc_addr  = cmd_busy ? array_addr : bus_acc_addr;
    assign acc_be    = cmd_busy ? cmd_acc_be : bus_acc_be;
    assign acc_wdata = cmd_busy ? cmd_acc_wdata : bus_acc_wdata;

    intel_43205_refresh u_refresh (
        .clk(clk), .init_i(init), .interval_i(interval), .count_i(count),
        .array_size_i(array_size), .addr_i(refresh_addr), .dis_scrub_report_i(diagnostic[4]),
        .dis_ecc_report_i(diagnostic[5]), .scrub_en_i(diagnostic[9]),
        .dis_refresh_i(diagnostic[10]), .cont_refresh_i(diagnostic[11]),
        .ecc_log_empty_i(ecc_log_empty), .count_we_o(count_we), .count_o(count_next),
        .addr_we_o(refresh_addr_we), .addr_o(refresh_addr_next), .clear_start_i(clear_start),
        .clear_busy_o(clear_busy), .op_req_o(op_req), .op_urgent_o(op_urgent),
        .op_clear_o(op_clear), .op_addr_o(op_addr), .op_start_i(op_start),
        .op_result_i(op_result), .op_correctable_i(op_correctable),
        .op_uncorrectable_i(op_uncorrectable), .op_writeback_o(op_writeback),
        .op_done_i(op_done), .scrub_error_o(scrub_error), .scrub_report_o(scrub_report));

    intel_43205_storage u_storage (
        .clk(clk), .init_i(init_i || init), .busy_o(storage_busy),
        .partial_type_i(device_type[13:12]), .ram_type_i(device_type[15:14]),
        .nominal_speed_i(device_type[8]), .spare_select_i(spare_select),
        .dis_correct_i(diagnostic[8]), .scrub_en_i(diagnostic[9]), .acc_req_i(acc_req),
        .acc_hold_i(clear_start || clear_busy), .acc_kind_i(acc_kind), .acc_addr_i(acc_addr),
        .acc_be_i(acc_be), .acc_wdata_i(acc_wdata), .acc_start_o(acc_start),
        .acc_result_o(acc_result), .acc_done_o(acc_done), .acc_correctable_o(acc_correctable),
        .acc_uncorrectable_o(acc_uncorrectable), .fbe_o(fbe), .rd_raw_o(rd_raw),
        .rd_data_o(rd_data), .rd_check_o(rd_check), .op_req_i(op_req), .op_urgent_i(op_urgent),
        .op_clear_i(op_clear), .op_addr_i(op_addr), .op_start_o(op_start),
        .op_result_o(op_result), .op_correctable_o(op_correctable),
        .op_uncorrectable_o(op_uncorrectable), .op_writeback_i(op_writeback),
        .op_done_o(op_done), .cur_addr_o(cur_addr), .syndrome_o(syndrome), .slad_o(slad_o),
        .slad_oe_o(slad_oe_o), .slad_i(slad_i), .ras_o(ras_o), .we_o(we_o), .dein_o(dein_o),
        .dein_next_o(dein_next_o),
        .refresh_o(refresh_o));

    // With staging, a corrected error is only logged (pp.5-11, 10-4).
    logic ecc_uncorr, ecc_corr;
    assign ecc_uncorr = (acc_uncorrectable && !diagnostic[5]) || (scrub_report && op_uncorrectable);
    assign ecc_corr   = (acc_correctable && !staging && !diagnostic[5])
                      || (scrub_report && !op_uncorrectable);

    intel_43205_errors u_errors (
        .clk(clk), .init_i(init), .berl_i(berl_i), .berlout_o(berlout_o),
        .err_array_i(err_array), .err_mbout_i(err_mbout), .err_macd_i(err_macd),
        .err_parity_i(parity_err), .ecc_uncorr_i(ecc_uncorr),
        .ecc_late_i(answered && !cmd_busy && acc_uncorrectable), .ecc_corr_i(ecc_corr),
        .reg_final_i(reg_final), .reg_final_write_i(reg_final_write),
        .reg_final_addr_i(reg_final_addr), .reg_final_data0_i(reg_final_data0),
        .master_i(master_o), .test_ok_i(test_ok), .module_id_i(module_id), .bus_id_i(bus_id),
        .spouse_id_i(spouse_id), .married_i(married), .bus_state_i(bus_state),
        .four_way_i(four_way), .redundant_i(device_type[11]), .dis_recovery_i(diagnostic[1]),
        .dis_report_i(diagnostic[3]), .log_last_i(log_last), .log_valid_o(log_valid),
        .log_type_o(log_type), .log_bus_o(log_bus), .log_module_o(log_module),
        .log_permanent_o(log_permanent), .toggle_bus_o(toggle_bus), .divorce_o(divorce),
        .module_off_o(module_off), .bus_state_we_o(bus_state_we),
        .bus_state_o(bus_state_next), .on_backup_o(on_backup), .failed_o(module_failed),
        .timer_end_i(timer_end), .stop_o(stop), .quiet_o(quiet), .timed_o(timed),
        .window_o(window));

    // ASSUMPTION: K51. BUSSEL is 1 for the bus whose ID has a 1 in the middle bit.
    assign bussel_o = bus_id[1] ^ on_backup ^ bussel_invert;

    intel_43205_checker u_checker (
        .clk(clk), .init_i(init), .init_pin_i(init_i), .master_pin_i(bchkin_i),
        .toggle_role_i(diagnostic[2]), .dis_macd_i(diagnostic[6]), .dis_slad_i(diagnostic[7]),
        .buffer_check_i(device_type[10]), .failed_i(module_failed), .master_o(master_o),
        .mbout_i(mbout_o), .bus_out_i({chk_o, ctl_o, macd_o}), .slad_oe_i(slad_oe_o),
        .slad_out_i(slad_o), .array_out_i({ras_o, we_o, dein_o, refresh_o}),
        .mbout_pin_i(mbout_i), .bus_pin_i({chk_i, ctl_i, macd_i}), .slad_pin_i(slad_i),
        .array_pin_i({ras_i, we_i, dein_i, refresh_i}), .parity_bad_i(parity_bad),
        .bchk_o(bchk_o), .bchkin_i(bchkin_i), .err_mbout_o(err_mbout), .err_macd_o(err_macd),
        .err_array_o(err_array), .test_begin_i(test_begin), .test_run_i(test_run),
        .test_reply_i(test_reply), .bussel_invert_o(bussel_invert), .test_ok_o(test_ok));

    logic unused_ok;
    assign unused_ok = &{1'b0, device_type[9], device_type[7:0], diagnostic[13:12]};

endmodule
