// iAPX 432 General Data Processor: the blocks of the 43201 and 43202 that are finished,
// connected as the two chips will be. Between them run only uI15:0, IS6:0 and the processor
// bus. Stage 6 of plans/implementation_plan.md: programs of data operators and branches run
// in one context, with its fault handler and trace events. The registers of that context are
// loaded from outside; the chips of stage 11 do not have the load port.
module intel_gdp_core #(
    parameter int unsigned OBJECT_ENTRIES = 8,
    parameter int unsigned TABLE_ENTRIES  = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    // Processor bus
    input  logic [15:0] acd_i,
    output logic [15:0] acd_o,
    output logic        acd_oe_o,
    output logic        prq_o,
    input  logic        ics_i,
    output logic        bout_mid_o,
    input  logic        alarm_i,
    input  logic        pclk_ni,           // PCLK/ of the 43202

    // Registers of the context, see intel_43202_execute
    input  logic        load_valid_i,
    output logic        load_ready_o,
    input  logic [2:0]  load_op_i,
    input  logic [3:0]  load_reg_i,
    input  logic [31:0] load_value_i,
    input  logic [15:0] load_length_i,

    // State after each instruction, for tests
    output logic        retire_o,
    output logic        idle_o,            // no process to run
    output logic [15:0] ip_o,
    output logic [15:0] sp_o,
    output logic        tos_valid_o,
    output logic [15:0] tos_o,
    output logic        stopped_o,         // after a fault without a handler or an operator without a routine
    output logic        unbuilt_o,         // it was the latter
    output logic [15:0] fault_code_o,
    output logic [15:0] fault_selector_o,
    output logic [15:0] fault_disp_o,
    output logic [79:0] exceptional_o      // after a floating-point fault other than a Domain Error
);
    logic [15:0] ui;
    logic [6:0]  is;
    logic [15:0] acd;
    assign acd = acd_oe_o ? acd_o : acd_i;

    // ------------------------------------------------------------------ 43201
    logic        restart;
    logic [3:0]  ip_low;
    logic [31:0] window;
    logic [6:0]  avail;
    logic        at_end, bus_error;
    logic [4:0]  take;
    logic        fetch, fetch_ready, code_end;
    logic        ins_valid, ins_error, message;
    logic [31:0] ins_data;
    logic [2:0]  ins_bytes;
    logic        valid, ready, undefined, fetch_fault, fetch_error, branch, absolute;
    logic [8:0]  length, size, opnd;
    logic [7:0]  operator_no;
    logic [15:0] target;
    logic [5:0]  mode, sel_mode, base_kind, index_kind;
    logic [23:0] sel_as, base_as, index_as;
    logic [47:0] sel_disp, direct, base_disp, index_disp;

    intel_43201_monitor u_monitor (
        .clk, .rst_n, .clear_i(1'b0), .acd_i(acd), .prq_i(prq_o), .ics_i(ics_i), .ins_valid_o(ins_valid),
        .ins_data_o(ins_data), .ins_bytes_o(ins_bytes), .ins_error_o(ins_error), .message_o(message), .taken_i(1'b0));

    // The 43202 holds the address: the 43201 only knows where in the first 2 bytes to start.
    /* verilator lint_off PINCONNECTEMPTY */
    intel_43201_fetch u_fetch (
        .clk, .rst_n, .restart_i(restart), .ip_i({12'd0, ip_low}), .req_o(fetch), .req_ready_i(fetch_ready),
        .req_addr_o(), .rsp_valid_i(ins_valid || code_end), .rsp_data_i(ins_data),
        .rsp_bytes_i(code_end ? 3'd0 : ins_bytes), .rsp_error_i(ins_error && !code_end), .window_o(window),
        .avail_o(avail), .end_o(at_end), .bus_error_o(bus_error), .take_i(take));

    intel_43201_decoder u_decoder (
        .clk, .rst_n, .restart_i(restart), .ip_i({12'd0, ip_low}), .window_i(window), .avail_i(avail),
        .end_i(at_end), .bus_error_i(bus_error), .take_o(take), .valid_o(valid), .ready_i(ready), .ip_o(),
        .length_o(length), .undefined_o(undefined), .fetch_fault_o(fetch_fault), .fetch_error_o(fetch_error),
        .operator_o(operator_no), .size_o(size), .opnd_o(opnd), .branch_o(branch), .absolute_o(absolute),
        .target_o(target), .mode_o(mode), .sel_mode_o(sel_mode), .sel_as_o(sel_as), .sel_disp_o(sel_disp),
        .direct_o(direct), .base_kind_o(base_kind), .base_as_o(base_as), .base_disp_o(base_disp),
        .index_kind_o(index_kind), .index_as_o(index_as), .index_disp_o(index_disp));
    /* verilator lint_on PINCONNECTEMPTY */

    intel_43201_sequencer u_sequencer (
        .clk, .rst_n, .restart_o(restart), .ip_low_o(ip_low), .valid_i(valid), .ready_o(ready), .length_i(length),
        .undefined_i(undefined), .fetch_fault_i(fetch_fault), .fetch_error_i(fetch_error),
        .operator_i(operator_no), .size_i(size), .opnd_i(opnd), .branch_i(branch), .absolute_i(absolute),
        .target_i(target), .mode_i(mode), .sel_mode_i(sel_mode), .sel_as_i(sel_as), .sel_disp_i(sel_disp),
        .direct_i(direct), .base_kind_i(base_kind), .base_as_i(base_as), .base_disp_i(base_disp),
        .index_kind_i(index_kind), .index_as_i(index_as), .index_disp_i(index_disp), .fetch_i(fetch),
        .fetch_ready_o(fetch_ready), .code_end_o(code_end), .message_i(message), .alarm_i, .ui_o(ui), .is_i(is),
        .stopped_o, .unbuilt_o);

    // ------------------------------------------------------------------ 43202
    logic        req_valid, req_ready, req_other, req_write, req_rmw, rsp_valid, rsp_error;
    logic [2:0]  req_length;
    logic [1:0]  req_modifier;
    logic [23:0] req_addr;
    logic [79:0] req_data, rsp_data;

    intel_43202_execute #(.OBJECT_ENTRIES(OBJECT_ENTRIES), .TABLE_ENTRIES(TABLE_ENTRIES)) u_execute (
        .clk, .rst_n, .pclk_ni, .ui_i(ui), .is_o(is), .load_valid_i, .load_ready_o, .load_op_i, .load_reg_i, .load_value_i,
        .load_length_i, .retire_o, .idle_o, .ip_o, .sp_o, .tos_valid_o, .tos_o, .fault_code_o,
        .fault_selector_o, .fault_disp_o, .exceptional_o, .req_valid_o(req_valid), .req_ready_i(req_ready),
        .req_other_o(req_other), .req_write_o(req_write), .req_rmw_o(req_rmw), .req_length_o(req_length),
        .req_modifier_o(req_modifier), .req_addr_o(req_addr), .req_data_o(req_data), .rsp_valid_i(rsp_valid),
        .rsp_error_i(rsp_error), .rsp_data_i(rsp_data));

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43202_bus u_bus (
        .clk, .rst_n, .clear_i(1'b0), .req_valid_i(req_valid), .req_ready_o(req_ready), .req_other_i(req_other),
        .req_write_i(req_write), .req_rmw_i(req_rmw), .req_length_i(req_length), .req_modifier_i(req_modifier),
        .req_addr_i(req_addr), .req_data_i(req_data), .cancel_i(1'b0), .rsp_valid_o(rsp_valid),
        .rsp_error_o(rsp_error), .rsp_cancelled_o(), .rsp_data_o(rsp_data), .locked_o(), .acd_i, .acd_o,
        .acd_oe_o, .prq_o, .ics_i, .bout_mid_o);
    /* verilator lint_on PINCONNECTEMPTY */

endmodule
