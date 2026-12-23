// iAPX 43204 without its pads: all blocks connected to each other. Signals are active high,
// except ICS, which is the level of the wired line. Shared pins appear as a value to drive
// and a value read back; only the master of a master/checker pair drives them (master_o).
module intel_43204_core (
    input  logic        clk,               // CLKA
    input  logic        init_i,

    // Processor bus. *_next belong to the next clock.
    input  logic [15:0] acd_i,
    input  logic        prq_i,
    input  logic        ics_i,
    output logic        ics_low_next_o,
    output logic [15:0] acd_next_o,
    output logic [1:0]  acd_oe_next_o,
    output logic        clr_next_o,        // Clear PU

    // Module group
    input  logic        mmal_i,
    input  logic        mmah_i,
    output logic        mmal_o,
    output logic        mmah_o,
    input  logic        merl_i,
    output logic        merlout_o,

    // Memory bus
    input  logic [15:0] macd_i,
    input  logic [2:0]  ctl_i,
    input  logic [1:0]  chk_i,
    output logic [15:0] macd_o,
    output logic [2:0]  ctl_o,
    output logic [1:0]  chk_o,
    output logic        mbout_o,
    input  logic        mbout_i,
    input  logic [1:0]  berl_i,
    output logic        berlout_o,
    output logic        bchk_o,
    input  logic        bchk_i,

    // Arbitration. These change and are sampled at the falling edge.
    input  logic        nreq_i,
    input  logic        rq_i,
    input  logic        cont_i,
    output logic        nreqout_o,
    output logic        rqout_o,
    input  logic        nreqout_i,
    input  logic        rqout_i,

    output logic        master_o,
    output logic        init_o             // INIT, or locked by bad parity
);

    logic        init, parity_bad, parity_err;

    // Registers
    logic        reg_req, reg_write, reg_own, cmd_valid;
    logic [4:0]  reg_addr;
    logic [1:0]  reg_be;
    logic [15:0] reg_wdata, reg_rdata;
    logic [12:0] log_last;
    logic        master_init, bchk_enable, redundant, married, shadow, dis_retry, disable_req;
    logic [5:0]  module_id, logical_id, spouse_id, node_id;
    logic [2:0]  bus_id, ipc, mask, ipc_clear;
    logic [3:0]  bus_state, bus_state_next;
    logic [6:0]  diagnostic;
    logic [7:0]  timeout_duration, timeout_msb, mem_start, mem_end, processor_id;
    logic        log_valid, log_permanent, divorce, module_off, bus_state_we, bad_access, bus_off;
    logic        reconfigure, merl_sent;
    logic [1:0]  ipc_set;
    logic [3:0]  log_type;
    logic [2:0]  log_bus;
    logic [5:0]  log_module;

    // The memory bus side has the register port first; the processor side waits.
    logic        own_req, own_write, own_grant, bus_req, bus_write;
    logic [4:0]  own_addr, bus_addr;
    logic [1:0]  own_be, bus_be;
    logic [15:0] own_wdata, bus_wdata;
    assign own_grant = !bus_req;
    assign reg_req   = bus_req || own_req;
    assign reg_own   = !bus_req;
    assign {reg_write, reg_addr, reg_be, reg_wdata} = bus_req
         ? {bus_write, bus_addr, bus_be, bus_wdata} : {own_write, own_addr, own_be, own_wdata};

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43204_regs u_regs (
        .clk(clk), .init_i(init_i), .acd_i(acd_i), .macd_i(macd_i),
        .macd_parity_err_i(parity_bad), .init_o(init), .req_i(reg_req), .write_i(reg_write),
        .own_i(reg_own), .addr_i(reg_addr), .be_i(reg_be), .wdata_i(reg_wdata),
        .rdata_o(reg_rdata), .cmd_valid_o(cmd_valid), .ipc_send_o(), .log_valid_i(log_valid),
        .log_type_i(log_type), .log_bus_i(log_bus), .log_module_i(log_module),
        .log_permanent_i(log_permanent), .divorce_i(divorce), .module_off_i(module_off),
        .bus_state_we_i(bus_state_we), .bus_state_i(bus_state_next), .bad_access_i(bad_access || bus_off),
        .ipc_set_i({reconfigure, ipc_set}), .ipc_clear_i(ipc_clear), .merl_sent_i(merl_sent),
        .prq_i(prq_i), .timeout_msb_i(timeout_msb), .log_last_o(log_last),
        .master_o(master_init), .bchk_enable_o(bchk_enable), .redundant_o(redundant),
        .module_id_o(module_id), .bus_id_o(bus_id), .logical_id_o(logical_id),
        .spouse_id_o(spouse_id), .married_o(married), .shadow_o(shadow),
        .dis_retry_o(dis_retry), .bus_state_o(bus_state), .disable_o(disable_req),
        .diagnostic_o(diagnostic), .timeout_duration_o(timeout_duration),
        .mem_start_o(mem_start), .mem_end_o(mem_end), .processor_id_o(processor_id),
        .test_data_o(), .ipc_o(ipc), .mask_o(mask));
    /* verilator lint_on PINCONNECTEMPTY */
    assign init_o  = init;
    // Arbitration always goes by the logical ID; a married pair is addressed by it too.
    assign node_id = married ? logical_id : module_id;

    // Phases
    logic        stop, open, waiting, timed, retry, timer_end, failed, module_failed;
    // A spouse completes what the module leaves unfinished (US 4,503,535, FIG. 3).
    always_ff @(posedge clk) module_failed <= module_off && !married && !init;

    // Processor side and its request
    logic        req_new, req_first, req_second, req_note, req_ready, rx_we, req_done, req_expired;
    logic [3:0]  req_op, req_len;
    logic [23:0] req_addr;
    logic [2:0]  tx_word, rx_word;
    logic [15:0] tx_data;
    intel_43204_acd u_acd (
        .clk(clk), .init_i(init), .acd_i(acd_i), .prq_i(prq_i), .ics_i(ics_i),
        .ics_low_next_o(ics_low_next_o), .acd_next_o(acd_next_o), .acd_oe_next_o(acd_oe_next_o),
        .mmal_i(mmal_i), .mmah_i(mmah_i), .mmal_o(mmal_o), .mmah_o(mmah_o),
        .open_i(open && !stop), .hold_i(waiting), .retry_i(retry), .stop_i(stop),
        .module_failed_i(module_failed), .bus_id_i(bus_id), .node_id_i(node_id),
        .bus_state_i(bus_state), .disable_i(disable_req), .mask_i(mask),
        .mem_start_i(mem_start), .mem_end_i(mem_end),
        .dis_retry_i(dis_retry), .diag_mode_i(diagnostic[4]), .bad_access_i(diagnostic[6]),
        .bad_access_o(bad_access), .ipc_i(ipc), .ipc_set_i({reconfigure, ipc_set}),
        .ipc_clear_o(ipc_clear), .reg_req_o(own_req), .reg_write_o(own_write),
        .reg_addr_o(own_addr), .reg_be_o(own_be), .reg_wdata_o(own_wdata),
        .reg_grant_i(own_grant), .reg_rdata_i(reg_rdata), .req_new_o(req_new),
        .req_first_o(req_first), .req_second_o(req_second), .req_note_o(req_note),
        .req_op_o(req_op), .req_len_o(req_len), .req_addr_o(req_addr), .req_ready_o(req_ready),
        .tx_word_i(tx_word),
        .tx_data_o(tx_data), .rx_we_i(rx_we), .rx_word_i(rx_word), .rx_data_i(macd_i),
        .req_done_i(req_done), .req_expired_i(req_expired));

    // Memory bus
    logic        arb_new, arb_won, arb_room, active, rq, cont;
    logic        reg_final, reg_final_write, test_reply;
    logic [4:0]  bus_final_addr;
    intel_43204_bus u_bus (
        .clk(clk), .init_i(init), .stop_i(stop), .quiet_i(!open), .timed_i(timed),
        .retry_i(retry), .timer_end_o(timer_end), .macd_i(macd_i), .ctl_i(ctl_i), .chk_i(chk_i),
        .macd_o(macd_o), .ctl_o(ctl_o), .chk_o(chk_o), .mbout_o(mbout_o),
        .parity_bad_o(parity_bad), .parity_err_o(parity_err), .rq_i(rq), .cont_i(cont),
        .arb_new_o(arb_new), .arb_won_i(arb_won), .arb_room_o(arb_room), .active_o(active),
        .bus_id_i(bus_id), .node_id_i(node_id), .processor_id_i(processor_id),
        .married_i(married), .shadow_i(shadow), .dis_parity_i(diagnostic[0]),
        .timeout_duration_i(timeout_duration), .timeout_msb_o(timeout_msb),
        .ipc_set_o(ipc_set), .reg_req_o(bus_req), .reg_write_o(bus_write),
        .reg_addr_o(bus_addr), .reg_be_o(bus_be), .reg_wdata_o(bus_wdata),
        .reg_rdata_i(reg_rdata), .reg_final_o(reg_final), .reg_final_write_o(reg_final_write),
        .reg_final_addr_o(bus_final_addr), .test_reply_o(test_reply), .req_new_i(req_new),
        .req_load_i(req_first || req_second), .req_note_i(req_note), .req_op_i(req_op),
        .req_len_i(req_len), .req_addr_i(req_addr), .req_ready_i(req_ready),
        .tx_word_o(tx_word), .tx_data_i(tx_data),
        .rx_we_o(rx_we), .rx_word_o(rx_word), .req_done_o(req_done),
        .req_expired_o(req_expired));

    intel_43204_arbiter u_arbiter (
`ifdef FORMAL
        .f_state_o(), .f_mode_o(), .f_bit_no_o(), .f_slots_o(), .f_place_o(), .f_waiting_o(),
`endif
        .clk(!clk), .flush_i(init || stop || (!open && !retry)), .new_i(arb_new),
        .load_i(retry), .load_first_i(req_first), .load_second_i(req_second), .won_o(arb_won),
        .id_i(logical_id), .room_i(arb_room), .active_i(active), .nreqout_o(nreqout_o),
        .rqout_o(rqout_o), .nreq_i(nreq_i), .rq_i(rq_i), .cont_i(cont_i), .rq_o(rq),
        .cont_o(cont));

    // Clear PU. ASSUMPTION: J42. CLR is asserted for one clock.
    assign clr_next_o = cmd_valid && reg_write && reg_addr == 5'h18;

    logic        test_ok, err_module, err_arb;
    // ASSUMPTION: J41. Four-way means that both address bits choose a bus (Table B-5).
    intel_43204_errors u_errors (
        .clk(clk), .init_i(init), .berl_i(berl_i), .berlout_o(berlout_o), .merl_i(merl_i),
        .merlout_o(merlout_o), .err_module_i(err_module), .err_arb_i(err_arb),
        .err_parity_i(parity_err), .cmd_write_i(cmd_valid && reg_write), .cmd_addr_i(reg_addr),
        .cmd_data_i(reg_wdata[1:0]),
        .test_final_i(reg_final && !reg_final_write && bus_final_addr == 5'h1B),
        .test_ok_i(test_ok), .master_i(master_o), .shadow_i(shadow), .module_id_i(module_id),
        .bus_id_i(bus_id), .spouse_id_i(spouse_id), .married_i(married),
        .bus_state_i(bus_state), .four_way_i(&mask[1:0]), .redundant_i(redundant),
        .dis_recovery_i(diagnostic[1]), .dis_report_i(diagnostic[3]), .log_last_i(log_last),
        .log_valid_o(log_valid), .log_type_o(log_type), .log_bus_o(log_bus),
        .log_module_o(log_module), .log_permanent_o(log_permanent), .divorce_o(divorce),
        .module_off_o(module_off), .bus_state_we_o(bus_state_we), .bus_state_o(bus_state_next),
        .bus_off_o(bus_off), .reconfigure_o(reconfigure), .merl_sent_o(merl_sent), .failed_o(failed),
        .timer_end_i(timer_end), .stop_o(stop), .open_o(open), .wait_o(waiting),
        .timed_o(timed), .retry_o(retry));

    intel_43204_checker u_checker (
        .clk(clk), .init_i(init), .master_init_i(master_init), .toggle_role_i(diagnostic[2]),
        .dis_macd_i(diagnostic[5]), .buffer_check_i(bchk_enable), .master_o(master_o),
        .mbout_i(mbout_o), .bus_out_i({chk_o, ctl_o, macd_o}), .rqout_i(rqout_o),
        .nreqout_i(nreqout_o), .mbout_pin_i(mbout_i), .bus_pin_i({chk_i, ctl_i, macd_i}),
        .rqout_pin_i(rqout_i), .nreqout_pin_i(nreqout_i), .parity_bad_i(parity_bad),
        .bchk_o(bchk_o), .bchk_pin_i(bchk_i), .err_module_o(err_module), .err_arb_o(err_arb),
        .test_reply_i(test_reply), .test_ok_o(test_ok));

    logic unused_ok;
    assign unused_ok = &{1'b0, failed};

endmodule
