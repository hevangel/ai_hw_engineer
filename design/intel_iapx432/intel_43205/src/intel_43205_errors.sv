// iAPX 43205 error reporting and recovery. Sources: 172487-001 ch.7 and 8, pp.6-10,
// C-3, C-4, C-12 to C-16, C-32, C-36 to C-39; US 4,438,494. K and J numbers refer to
// the ledgers of the 43205 and 43204 specifications.
//
// The MCU reports on BERL only. The BIUs pass a report on, and the message with
// sequence bit 1 ends the reporting cycle in every node. Then come a quiet interval
// and the permanent error window, both of the length of a bus timeout.
module intel_43205_errors (
    input  logic        clk,
    input  logic        init_i,

    // BERL, active high
    input  logic [1:0]  berl_i,
    output logic        berlout_o,

    // Errors found in this clock
    input  logic        err_array_i,       // FRC on the array side
    input  logic        err_mbout_i,
    input  logic        err_macd_i,        // FRC on the memory bus, or buffer check
    input  logic        err_parity_i,
    input  logic        ecc_uncorr_i,
    input  logic        ecc_late_i,        // the partner had already replied
    input  logic        ecc_corr_i,

    // Commands whose reply is final
    input  logic        reg_final_i,
    input  logic        reg_final_write_i,
    input  logic [4:0]  reg_final_addr_i,
    input  logic        reg_final_data0_i,
    input  logic        master_i,
    input  logic        test_ok_i,

    // Registers
    input  logic [5:0]  module_id_i,
    input  logic [2:0]  bus_id_i,
    input  logic [5:0]  spouse_id_i,
    input  logic        married_i,
    input  logic [3:0]  bus_state_i,
    input  logic        four_way_i,
    input  logic        redundant_i,
    input  logic        dis_recovery_i,    // Diagnostic bit 1
    input  logic        dis_report_i,      // Diagnostic bit 3
    input  logic [12:0] log_last_i,
    output logic        log_valid_o,
    output logic [3:0]  log_type_o,
    output logic [2:0]  log_bus_o,
    output logic [5:0]  log_module_o,
    output logic        log_permanent_o,
    output logic        toggle_bus_o,
    output logic        divorce_o,
    output logic        module_off_o,
    output logic        bus_state_we_o,
    output logic [3:0]  bus_state_o,

    output logic        on_backup_o,       // the back-up bus is in use
    output logic        failed_o,          // this module has failed for good

    // Phases
    input  logic        timer_end_i,
    output logic        stop_o,            // drop everything in progress
    output logic        quiet_o,
    output logic        timed_o,
    output logic        window_o
);

    localparam logic [3:0] Unsafe      = 4'd13;
    localparam logic [3:0] BusModHigh  = 4'd11;
    localparam logic [3:0] NoError     = 4'd10;
    localparam logic [3:0] Module      = 4'd9;
    localparam logic [3:0] BusModLow   = 4'd7;
    localparam logic [3:0] Uncorr      = 4'd6;
    localparam logic [3:0] Corr        = 4'd5;
    localparam logic [3:0] TestReport  = 4'd4;
    localparam logic [3:0] Interchange = 4'd3;
    localparam logic [3:0] Attach      = 4'd2;
    localparam logic [3:0] Detach      = 4'd1;
    localparam logic [3:0] Toggle      = 4'd0;

    localparam logic [1:0] PhRun    = 2'd0;
    localparam logic [1:0] PhReport = 2'd1;  // a report is on its way through the system
    localparam logic [1:0] PhWait   = 2'd2;
    localparam logic [1:0] PhWindow = 2'd3;
    logic [1:0] phase;
    logic       open;                      // errors count, and the bus runs
    assign open     = phase == PhRun || phase == PhWindow;
    assign quiet_o  = !open;
    // The window runs on while a report comes in, and the interval after the report is
    // a new one. from_window: this report can still end inside the window.
    logic       from_window, final_msg;
    assign timed_o  = phase == PhWait || phase == PhWindow
                    || (phase == PhReport && from_window && !final_msg);
    assign window_o = phase == PhWindow;

    // The bus in use. States 0100, 1010 and 1100 use the back-up bus (p.C-14).
    logic [2:0] bus_now;
    assign on_backup_o = bus_state_i[2] ? !bus_state_i[0] : bus_state_i[3];
    assign bus_now     = bus_id_i ^ {1'b0, on_backup_o, 1'b0};

    // ----------------------------------------------------------- commands
    // They act through a report, sent one clock after their reply is final.
    logic       cmd_send;
    logic [3:0] cmd_type;
    assign toggle_bus_o = reg_final_i && reg_final_write_i && reg_final_addr_i == 5'h17;
    always_ff @(posedge clk) begin
        cmd_send <= 1'b0;
        if (reg_final_i && open && !init_i) begin
            unique case (reg_final_addr_i)
                5'h17: begin cmd_type <= Toggle;      cmd_send <= reg_final_write_i; end
                5'h1B: begin cmd_type <= test_ok_i ? NoError : Module;
                             cmd_send <= !reg_final_write_i; end
                // Data bit 0 names the component: 1 is the master (K7).
                5'h1C: begin cmd_type <= TestReport;
                             cmd_send <= reg_final_write_i && reg_final_data0_i == master_i; end
                5'h1D: begin cmd_type <= Interchange; cmd_send <= reg_final_write_i; end
                5'h1E: begin cmd_type <= Detach;      cmd_send <= reg_final_write_i; end
                5'h1F: begin cmd_type <= Attach;      cmd_send <= reg_final_write_i; end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------- errors
    // ASSUMPTION: K45. The highest type wins, as on the line (Table 7-1).
    logic        unsafe_found, unsafe_kept; // kept until it has been logged (p.8-3)
    logic        line_flag, line_due;      // fault on BERL: to be reported in the window
    logic        failed, isolated, muted;
    logic        found, is_error;
    logic [3:0]  found_type;
    assign unsafe_found = err_array_i || (ecc_uncorr_i && ecc_late_i);
    // ASSUMPTION: K46. A module and bus that have both failed stay mute until INIT.
    assign muted = dis_report_i || isolated;
    always_comb begin
        found    = 1'b1;
        is_error = 1'b1;
        if (unsafe_found || unsafe_kept)   found_type = Unsafe;
        else if (err_mbout_i || line_due)  found_type = BusModHigh;
        else if (err_macd_i)               found_type = Module;
        else if (err_parity_i)             found_type = BusModLow;
        else if (ecc_uncorr_i)             found_type = Uncorr;
        else if (ecc_corr_i)               found_type = Corr;
        else begin
            found_type = cmd_type;
            found      = cmd_send;
            is_error   = cmd_send && cmd_type == Module;
        end
        if (failed && is_error) found_type = BusModLow;
        if (!open || init_i) found = 1'b0;
    end

    // --------------------------------------------------------------- BERL
    logic       start, done, bad, seq, can_send;
    logic [3:0] in_type;
    logic [2:0] in_bus;
    logic [5:0] in_module;
    // ASSUMPTION: K47. A report names the bus in use, which on the back-up bus is not
    // the one in the Bus ID register: the ID is the physical location (p.7-5).
    intel_43205_report_line u_berl (
        .clk(clk), .init_i(init_i), .line_i(berl_i), .line_o(berlout_o),
        .send_i(found && !muted), .seq_i(1'b0), .type_i(found_type), .bus_i(bus_now),
        .module_i(module_id_i), .can_send_o(can_send), .start_o(start), .done_o(done),
        .bad_o(bad), .seq_o(seq), .type_o(in_type), .bus_o(in_bus), .module_o(in_module));
    assign stop_o = start && open;

    // The second message on BERL is always the last one. A bad one still ends the
    // cycle, or this node would fall out of step.
    // ASSUMPTION: K48. It is taken as No Error from this node (p.7-9, for BIUs). If the
    // sequence bit itself is wrong and this bus had no first message, it cannot be told
    // from a first message, and the node waits for the next one.
    logic seen_first;
    logic [3:0] rep_type;
    logic [2:0] rep_bus;
    logic [5:0] rep_module;
    assign final_msg  = phase == PhReport && (done ? seq : bad && (seen_first || seq));
    assign rep_type   = done ? in_type : NoError;
    assign rep_bus    = done ? in_bus : bus_now;
    assign rep_module = done ? in_module : module_id_i;

    // ----------------------------------------------------------- decision
    // Areas and permanent errors: Tables 7-1 and 7-2, p.8-6. Correctable errors,
    // commands and No Error are never permanent. A repeat counts if its report is complete
    // by the last clock of the window (43204 ledger J24).
    logic on_bus, on_module, repeated, permanent, act;
    always_comb begin
        unique case (rep_type)
            4'd15, 4'd12, 4'd8:   {on_bus, on_module} = 2'b10;
            4'd14, 4'd13, 4'd9, 4'd6: {on_bus, on_module} = 2'b01;
            4'd11, 4'd7:          {on_bus, on_module} = 2'b11;
            default:              {on_bus, on_module} = 2'b00;
        endcase
        repeated  = from_window && log_last_i[12:9] == rep_type && (on_bus || on_module)
                  && (!on_bus || log_last_i[8:6] == rep_bus)
                  && (!on_module || log_last_i[5:0] == rep_module);
        permanent = rep_type == Unsafe || repeated;
    end
    // ASSUMPTION: K49. Disable Recovery leaves only Interchange in force (C-15).
    assign act = final_msg && !dis_recovery_i;

    logic mine_failed, up, down, in_pair, rep_normal;
    assign mine_failed = act && permanent && on_module && rep_module == module_id_i;
    assign in_pair     = {rep_bus[2], rep_bus[0]} == {bus_id_i[2], bus_id_i[0]};
    assign rep_normal  = rep_bus[1] == bus_id_i[1];
    assign down        = act && in_pair && ((permanent && on_bus) || rep_type == Detach);
    assign up          = act && in_pair && rep_type == Attach;  // the partner of rep_bus

    logic [3:0] next_state;
    intel_43205_bus_switch u_switch (
        .state_i(bus_state_i), .four_way_i(four_way_i), .redundant_i(redundant_i), .spare_i(1'b0),
        .up_normal_i(up && !rep_normal), .up_backup_i(up && rep_normal),
        .down_normal_i(down && rep_normal), .down_backup_i(down && !rep_normal),
        .interchange_i(final_msg && rep_type == Interchange), .state_o(next_state));

    assign module_off_o   = mine_failed;
    assign divorce_o      = act && permanent && on_module && married_i
                          && rep_module == spouse_id_i;
    // ASSUMPTION: K50. A failed module stays on its bus and must not reach the other
    // one (pp.5-16, 8-7), so its bus state does not change any more.
    assign bus_state_we_o = next_state != bus_state_i && !failed && !mine_failed;
    assign bus_state_o    = next_state;

    // ---------------------------------------------------------------- log
    // A node that may not report logs its own errors (p.C-15).
    logic own_log;
    assign own_log         = found && is_error && muted;
    assign log_valid_o     = final_msg || own_log;
    assign log_type_o      = final_msg ? rep_type : found_type;
    assign log_bus_o       = final_msg ? rep_bus : bus_now;
    assign log_module_o    = final_msg ? rep_module : module_id_i;
    assign log_permanent_o = final_msg && permanent;
    assign failed_o        = failed;

    always_ff @(posedge clk) begin
        unique case (phase)
            PhRun, PhWindow: begin
                seen_first <= 1'b0;
                if (start) begin
                    phase       <= PhReport;
                    from_window <= phase == PhWindow && !timer_end_i;
                    line_due    <= 1'b0;
                end else if (timer_end_i) begin
                    phase <= PhRun;
                end
            end
            PhReport: begin
                if (done || bad) seen_first <= 1'b1;
                if (bad) line_flag <= 1'b1;
                if (timer_end_i) from_window <= 1'b0;
                if (final_msg) begin
                    phase     <= PhWait;
                    line_due  <= line_flag || bad;
                    line_flag <= 1'b0;
                end
            end
            PhWait: if (timer_end_i) phase <= PhWindow;
        endcase

        // Array damage may go unseen on a retry, so it is never forgotten.
        if (unsafe_found && !failed && !muted) unsafe_kept <= 1'b1;
        if (final_msg && rep_type == Unsafe && rep_module == module_id_i) unsafe_kept <= 1'b0;
        if (muted) unsafe_kept <= 1'b0;

        if (mine_failed) begin
            failed      <= 1'b1;
            unsafe_kept <= 1'b0;
        end
        if ((failed || mine_failed) && down && rep_bus == bus_now) isolated <= 1'b1;

        if (init_i) begin
            phase       <= PhRun;
            from_window <= 1'b0;
            failed      <= 1'b0;
            isolated    <= 1'b0;
            unsafe_kept <= 1'b0;
            line_flag   <= 1'b0;
            line_due    <= 1'b0;
        end
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, can_send};

endmodule
