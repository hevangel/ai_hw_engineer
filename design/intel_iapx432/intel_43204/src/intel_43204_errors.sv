// Error reporting and recovery of a BIU. Sources: 172487-001 ch.7 and 8, pp.6-10, B-3,
// B-11, B-25 to B-29; US 4,438,494 and US 4,503,535. J numbers refer to spec/spec.md, K
// numbers to the 43205 specification, where a rule is shared.
//
// A report runs over BERL (sequence bit 0), then over MERL, then over every BERL (sequence
// bit 1). That last message ends the reporting cycle in every node. Then come a waiting
// period and the permanent error window, both of the length of a bus timeout.
module intel_43204_errors (
    input  logic        clk,
    input  logic        init_i,

    // Report lines, active high
    input  logic [1:0]  berl_i,
    output logic        berlout_o,
    input  logic        merl_i,
    output logic        merlout_o,

    // Errors found in this clock
    input  logic        err_module_i,      // FRC on MACD or NREQOUT, or buffer check
    input  logic        err_arb_i,         // FRC on RQOUT or MBOUT
    input  logic        err_parity_i,

    // Commands whose reply is final
    input  logic        cmd_write_i,
    input  logic [4:0]  cmd_addr_i,
    input  logic [1:0]  cmd_data_i,
    input  logic        test_final_i,
    input  logic        test_ok_i,

    // Registers
    input  logic        master_i,
    input  logic        shadow_i,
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
    output logic        divorce_o,
    output logic        module_off_o,      // this module has failed for good
    output logic        bus_state_we_o,
    output logic [3:0]  bus_state_o,
    output logic        bus_off_o,         // this bus goes out of use
    output logic        reconfigure_o,     // tell the processor
    output logic        merl_sent_o,
    output logic        failed_o,

    // Phases
    input  logic        timer_end_i,
    output logic        stop_o,            // drop everything on the memory bus
    output logic        open_o,            // the memory bus runs
    output logic        wait_o,
    output logic        timed_o,
    output logic        retry_o            // last clock of the waiting period
);

    localparam logic [3:0] BerlError   = 4'd15;
    localparam logic [3:0] MerlError   = 4'd14;
    localparam logic [3:0] Arbitration = 4'd12;
    localparam logic [3:0] NoError     = 4'd10;
    localparam logic [3:0] Module      = 4'd9;
    localparam logic [3:0] Parity      = 4'd8;
    localparam logic [3:0] BusModLow   = 4'd7;
    localparam logic [3:0] Unsafe      = 4'd13;
    localparam logic [3:0] TestReport  = 4'd4;
    localparam logic [3:0] Interchange = 4'd3;
    localparam logic [3:0] Attach      = 4'd2;
    localparam logic [3:0] Detach      = 4'd1;

    localparam logic [1:0] PhRun    = 2'd0;
    localparam logic [1:0] PhReport = 2'd1;
    localparam logic [1:0] PhWait   = 2'd2;
    localparam logic [1:0] PhWindow = 2'd3;
    logic [1:0] phase;
    logic       from_window, final_msg;
    assign open_o  = phase == PhRun || phase == PhWindow;
    assign wait_o  = phase == PhWait;
    assign retry_o = phase == PhWait && timer_end_i && !init_i;
    // As in the 43205: a report that ends inside the window still counts (J24).
    assign timed_o = phase == PhWait || phase == PhWindow
                   || (phase == PhReport && from_window && !final_msg);

    // ----------------------------------------------------------- commands
    logic       cmd_send;
    logic [3:0] cmd_type;
    always_ff @(posedge clk) begin
        cmd_send <= 1'b0;
        if (test_final_i) begin
            cmd_type <= test_ok_i ? NoError : Module;
            cmd_send <= 1'b1;
        end else if (cmd_write_i) begin
            unique case (cmd_addr_i)
                5'h1C: begin cmd_type <= TestReport;  cmd_send <= cmd_data_i == {shadow_i, master_i}; end
                5'h1D: begin cmd_type <= Interchange; cmd_send <= 1'b1; end
                5'h1E: begin cmd_type <= Detach;      cmd_send <= 1'b1; end
                5'h1F: begin cmd_type <= Attach;      cmd_send <= 1'b1; end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------- errors
    // Faults on the report lines wait for the next reporting cycle (p.7-9).
    logic       berl_flag, merl_flag, berl_due, merl_due, override;
    logic       failed, bus_dead, muted, found, is_error;
    logic [3:0] found_type;
    // A module that has failed reports on; a bus that has failed does not (p.8-7).
    assign muted = dis_report_i || bus_dead;
    always_comb begin
        found    = 1'b1;
        is_error = 1'b1;
        if (berl_due)          found_type = BerlError;
        else if (merl_due)     found_type = MerlError;
        // A module error outranks an arbitration error (p.5-15).
        else if (err_module_i) found_type = Module;
        else if (err_arb_i)    found_type = Arbitration;
        else if (err_parity_i) found_type = Parity;
        else begin
            found_type = cmd_type;
            found      = cmd_send;
            is_error   = cmd_send && cmd_type == Module;
        end
        if (failed && is_error) found_type = BusModLow;
        if (!open_o || init_i) found = 1'b0;
    end

    // --------------------------------------------------------------- MERL
    // The module's own line. A failed module ignores it (p.8-7).
    logic        m_start, m_done, m_bad, m_can_send, m_send, m_lost;
    logic [3:0]  m_type;
    logic [2:0]  m_bus;
    logic [5:0]  m_module;
    logic [12:0] own_fault;                // what is passed on for an unreadable message
    /* verilator lint_off PINCONNECTEMPTY */
    logic [12:0] b_word;
    intel_43205_report_line u_merl (
        .clk(clk), .init_i(init_i), .line_i({2{merl_i && !failed}}), .line_o(merlout_o),
        .send_i(m_send), .seq_i(1'b1), .type_i(b_word[12:9]), .bus_i(b_word[8:6]),
        .module_i(b_word[5:0]), .can_send_o(m_can_send), .start_o(m_start), .done_o(m_done),
        .bad_o(m_bad), .seq_o(), .type_o(m_type), .bus_o(m_bus), .module_o(m_module));
    /* verilator lint_on PINCONNECTEMPTY */

    // --------------------------------------------------------------- BERL
    logic        b_start, b_done, b_bad, b_seq, b_can_send, b_send, b_lost;
    logic [3:0]  b_type;
    logic [2:0]  b_bus;
    logic [5:0]  b_module;
    logic        pass_on;                  // the message of phase 3 waits for the line
    logic [12:0] pass_word;
    logic        send_first;
    assign send_first = found && !muted && !pass_on;
    assign b_send     = (pass_on && !final_msg) || send_first;
    logic [12:0] b_out;
    assign b_out = pass_on ? pass_word : {found_type, bus_id_i, module_id_i};
    intel_43205_report_line u_berl (
        .clk(clk), .init_i(init_i), .line_i(berl_i), .line_o(berlout_o), .send_i(b_send),
        .seq_i(pass_on), .type_i(b_out[12:9]), .bus_i(b_out[8:6]), .module_i(b_out[5:0]),
        .can_send_o(b_can_send), .start_o(b_start), .done_o(b_done), .bad_o(b_bad),
        .seq_o(b_seq), .type_o(b_type), .bus_o(b_bus), .module_o(b_module));

    // ASSUMPTION: J39. A sent message that nobody could hear, because the line is stuck,
    // counts as a bad one at its last bit.
    logic [4:0]  b_count, m_count;
    logic        b_heard, m_heard, b_phase3;
    assign b_lost = b_count == 5'd1 && !b_heard && !b_start;
    assign m_lost = m_count == 5'd1 && !m_heard && !m_start && !failed;
    always_ff @(posedge clk) begin
        if (b_count != 5'd0) b_count <= b_count - 5'd1;
        if (m_count != 5'd0) m_count <= m_count - 5'd1;
        if (b_start) b_heard <= 1'b1;
        if (m_start) m_heard <= 1'b1;
        if (b_send && b_can_send) begin
            b_count  <= 5'd17;
            b_heard  <= 1'b0;
            b_phase3 <= pass_on;
        end
        if (m_send && m_can_send) begin
            m_count <= 5'd17;
            m_heard <= 1'b0;
        end
        if (init_i) {b_count, m_count} <= '0;
    end

    // An unreadable message becomes No Error from this node, or an error of the line itself
    // if the last cycle had one already (p.7-9).
    logic        b_fault, m_fault, b_first, b_last;
    logic        seen_first;               // of this cycle
    assign b_fault   = b_bad || b_lost;
    assign m_fault   = m_bad || m_lost;
    assign own_fault = {!override ? NoError : m_fault ? MerlError : BerlError, bus_id_i, module_id_i};
    // Is it the last message? A bad one is, if this node has seen the first one, or has
    // passed the message on itself (K48).
    logic        m_seen, passed;
    assign b_last  = b_done ? b_seq : b_lost ? b_phase3 : b_bad && (seen_first || b_seq || passed);
    assign b_first = (b_done || b_fault) && !b_last;
    assign b_word      = b_done ? {b_type, b_bus, b_module} : own_fault;

    // First over MERL, unless that line is in use: then its message has priority (p.7-8).
    assign m_send = b_first && (phase == PhReport || b_lost) && !m_seen && !failed && !bus_dead;

    // ASSUMPTION: J40. If a cycle gets stuck, because a first message has no sequel, the BIU
    // ends it with No Error.
    logic [6:0]  idle_time;
    logic        stuck;
    assign stuck = idle_time == 7'd127;

    assign final_msg = (phase == PhReport && b_last) || (b_lost && b_phase3);
    logic [3:0]  rep_type;
    logic [2:0]  rep_bus;
    logic [5:0]  rep_module;
    assign {rep_type, rep_bus, rep_module} = b_lost ? pass_word : b_word;
    assign stop_o      = (b_start || (b_lost && b_phase3)) && open_o;
    assign merl_sent_o = m_send && m_can_send;

    // ----------------------------------------------------------- decision
    // As in the 43205: Tables 7-1 and 7-2, p.8-6.
    logic on_bus, on_module, repeated, permanent, act;
    always_comb begin
        unique case (rep_type)
            4'd15, 4'd12, 4'd8:       {on_bus, on_module} = 2'b10;
            4'd14, 4'd13, 4'd9, 4'd6: {on_bus, on_module} = 2'b01;
            4'd11, 4'd7:              {on_bus, on_module} = 2'b11;
            default:                  {on_bus, on_module} = 2'b00;
        endcase
        repeated  = from_window && log_last_i[12:9] == rep_type && (on_bus || on_module)
                  && (!on_bus || log_last_i[8:6] == rep_bus)
                  && (!on_module || log_last_i[5:0] == rep_module);
        permanent = rep_type == Unsafe || repeated;
    end
    // ASSUMPTION: K49. Disable Recovery leaves only Interchange in force.
    assign act = final_msg && !dis_recovery_i;

    logic mine_failed, up, down, in_pair, rep_normal;
    assign mine_failed = act && permanent && on_module && rep_module == module_id_i;
    assign in_pair     = {rep_bus[2], rep_bus[0]} == {bus_id_i[2], bus_id_i[0]};
    assign rep_normal  = rep_bus[1] == bus_id_i[1];
    assign down        = act && in_pair && ((permanent && on_bus) || rep_type == Detach);
    assign up          = act && in_pair && rep_type == Attach;  // the partner of rep_bus

    logic [3:0] next_state;
    intel_43205_bus_switch u_switch (
        .state_i(bus_state_i), .four_way_i(four_way_i), .redundant_i(redundant_i),
        .spare_i(bus_id_i[1]), .up_normal_i(up && !rep_normal), .up_backup_i(up && rep_normal),
        .down_normal_i(down && rep_normal), .down_backup_i(down && !rep_normal),
        .interchange_i(final_msg && rep_type == Interchange), .state_o(next_state));

    assign module_off_o   = mine_failed;
    // The failed module leaves the pair too (US 4,503,535), or both would answer to the
    // logical ID.
    assign divorce_o      = mine_failed || (act && permanent && on_module && married_i
                                            && rep_module == spouse_id_i);
    assign bus_state_we_o = mine_failed || (next_state != bus_state_i && !failed);
    assign bus_state_o    = mine_failed ? 4'b0000 : next_state;
    assign bus_off_o      = bus_state_we_o && bus_state_i[1:0] != 2'b00 && bus_state_o[1:0] == 2'b00;
    assign reconfigure_o  = act && permanent;
    assign failed_o       = failed;

    // ---------------------------------------------------------------- log
    // A node that may not report logs its own errors (p.10-1).
    logic own_log;
    assign own_log         = found && is_error && muted;
    assign log_valid_o     = final_msg || own_log;
    assign log_type_o      = final_msg ? rep_type : found_type;
    assign log_bus_o       = final_msg ? rep_bus : bus_id_i;
    assign log_module_o    = final_msg ? rep_module : module_id_i;
    assign log_permanent_o = final_msg && permanent;

    always_ff @(posedge clk) begin
        unique case (phase)
            PhRun, PhWindow: begin
                seen_first <= 1'b0;
                if (b_start) begin
                    phase       <= PhReport;
                    from_window <= phase == PhWindow && !timer_end_i;
                end else if (timer_end_i) begin
                    phase <= PhRun;
                end
            end
            PhReport: begin
                if (b_done || b_fault) seen_first <= 1'b1;
                if (timer_end_i) from_window <= 1'b0;
            end
            PhWait: if (timer_end_i) phase <= PhWindow;
        endcase

        if (m_start || m_send) m_seen <= 1'b1;
        if (phase == PhWait) begin
            m_seen <= 1'b0;                // too late for the last cycle
        end else if (m_done || m_fault) begin
            pass_on   <= 1'b1;
            pass_word <= m_done ? {m_type, m_bus, m_module} : own_fault;
        end else if (stuck) begin
            pass_on   <= 1'b1;
            pass_word <= own_fault;
        end else if (pass_on && b_can_send) begin
            pass_on   <= 1'b0;
            passed    <= 1'b1;
        end

        if (phase != PhReport || b_start || m_start || b_send) idle_time <= 7'd0;
        else idle_time <= idle_time + 7'd1;

        if (((send_first && b_can_send) || own_log) && berl_due) berl_due <= 1'b0;
        if (((send_first && b_can_send) || own_log) && !berl_due) merl_due <= 1'b0;
        if (b_fault) berl_flag <= 1'b1;
        if (m_fault) merl_flag <= 1'b1;
        if (final_msg) begin
            phase      <= PhWait;
            pass_on    <= 1'b0;
            m_seen     <= 1'b0;
            passed     <= 1'b0;
            berl_due   <= berl_flag || b_fault;
            merl_due   <= merl_flag || m_fault;
            override   <= berl_flag || b_fault || merl_flag || m_fault;
            {berl_flag, merl_flag} <= 2'b00;
            from_window <= 1'b0;
        end

        if (mine_failed) failed <= 1'b1;
        if (act && permanent && on_bus && rep_bus == bus_id_i) bus_dead <= 1'b1;
        else if (up && !rep_normal) bus_dead <= 1'b0;

        if (init_i) begin
            phase <= PhRun;
            {from_window, failed, bus_dead, seen_first, m_seen, pass_on, passed} <= '0;
            {berl_flag, merl_flag, berl_due, merl_due, override} <= '0;
        end
    end

endmodule
