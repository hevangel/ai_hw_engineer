module amd_am9513 #(
    parameter bit REV_A = 1'b0
) (
    input  logic        clk, rst_n,
    input  logic        cs_n, rd_n, wr_n, c_d,
    input  logic [15:0] db_i,
    output logic [15:0] db_o,
    output logic [1:0]  db_oe,
    input  logic        f1,
    input  logic [4:0]  src, gate,
    output logic [4:0]  out, out_oe,
    output logic        fout
);
    logic [15:0] master, mode [0:4], load_reg [0:4], hold_reg [0:4];
    logic [15:0] count [0:4], alarm [0:1];
    logic [4:0] tc, output_toggle;
    logic [4:0] status_out;
    logic [7:0] status;
    logic [4:0] pointer, next_pointer;
    logic low_byte, next_low_byte;
    logic [15:0] prefetch;
    logic f1_prev, scale_bcd;
    logic [15:0] scaler;
    logic [4:0] timebase;
    logic fout_source, fout_prev;
    logic [4:0] fout_div, fout_phase;
    logic [7:0] fout_config;

    wire selected_read = !cs_n && !rd_n && wr_n;
    wire selected_write = !cs_n && !wr_n && rd_n;
    logic reading, writing;
    logic data_cycle, data_word;
    wire access_done = data_cycle && !selected_read && !selected_write;
    wire bus_write = rst_n && selected_write && !writing;
    wire data_write = bus_write && !c_d;
    wire [7:0] command = db_i[7:0];
    wire command_write = bus_write && c_d && (!master[13] || (&db_i[15:8]));
    wire master_reset = command_write && command == 8'hff;
    wire pointer_write = command_write && command[7:5] == 0 &&
                         command[2:0] != 0 && command[2:0] != 6;
    wire [1:0] element = pointer[4:3];
    wire [2:0] group = pointer[2:0];
    wire pointer_status = pointer == 5'h1f;

    function automatic [15:0] bus_merge(input [15:0] previous);
        if (master[13])
            bus_merge = db_i;
        else if (low_byte)
            bus_merge = {previous[15:8], db_i[7:0]};
        else
            bus_merge = {db_i[7:0], previous[7:0]};
    endfunction

    function automatic [15:0] register_data(input [4:0] address);
        register_data = 0;
        if (address[2:0] == 7) begin
            case (address[4:3])
                0: register_data = alarm[0];
                1: register_data = alarm[1];
                2: register_data = master;
                3: register_data = {8'b0, status};
            endcase
        end
        for (integer n = 0; n < 5; n = n + 1) begin
            if (address[2:0] == 3'(n + 1)) begin
                case (address[4:3])
                    0: register_data = mode[n];
                    1: register_data = load_reg[n];
                    default: register_data = hold_reg[n];
                endcase
            end
        end
    endfunction

    always_comb begin
        next_pointer = pointer;
        if (!master[14] && data_word) begin
            if (group == 7) begin
                case (element)
                    0, 1: next_pointer[4:3] = element + 2'd1;
                    2: next_pointer[4:3] = 0;
                    default: next_pointer = pointer;
                endcase
            end else if (group >= 1 && group <= 5) begin
                if (element < 2)
                    next_pointer[4:3] = element + 2'd1;
                else begin
                    next_pointer[4:3] = element == 3 ? 2'd3 : 2'd0;
                    next_pointer[2:0] = group == 5 ? 3'd1 : group + 3'd1;
                end
            end
        end
        next_low_byte = master[13] || data_word;
    end

    assign status = {2'b0, status_out, low_byte};

    always_comb begin
        db_o = 0;
        db_oe = 0;
        if (rst_n && selected_read) begin
            db_oe = {master[13], 1'b1};
            if (c_d)
                db_o = {8'b0, status};
            else if (master[13])
                db_o = prefetch;
            else if (pointer_status || low_byte)
                db_o = {8'b0, prefetch[7:0]};
            else
                db_o = {8'b0, prefetch[15:8]};
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            reading <= 0;
            writing <= 0;
            data_cycle <= 0;
            data_word <= 0;
            // ASSUMPTION: Seed unspecified power-up address and read latch.
            pointer <= 0;
            low_byte <= 1;
            prefetch <= 0;
            master <= 0;
            alarm[0] <= 0;
            alarm[1] <= 0;
        end else begin
            reading <= selected_read;
            writing <= selected_write;
            // ASSUMPTION: Accept one transfer per sampled strobe. Hold the
            // prefetched value until release, even on a long read.
            if ((!reading && selected_read) || (!writing && selected_write)) begin
                data_cycle <= !c_d;
                data_word <= master[13] || !low_byte;
            end else if (access_done) begin
                data_cycle <= 0;
                pointer <= next_pointer;
                low_byte <= next_low_byte;
                if (next_pointer == 5'h1f)
                    prefetch <= {8'b0, status[7:1], next_low_byte};
                else
                    prefetch <= register_data(next_pointer);
            end

            if (pointer_write) begin
                pointer <= command[4:0];
                low_byte <= 1;
                if (command[4:0] == 5'h1f)
                    prefetch <= {8'b0, status[7:1], 1'b1};
                else
                    prefetch <= register_data(command[4:0]);
            end

            if (data_write && group == 7) begin
                case (element)
                    0: alarm[0] <= bus_merge(alarm[0]);
                    1: alarm[1] <= bus_merge(alarm[1]);
                    2: begin
                        master <= bus_merge(master);
                        if (master[13] || (!low_byte && db_i[5]))
                            low_byte <= 1;
                    end
                    default: begin end
                endcase
            end

            if (command_write) begin
                // ASSUMPTION: Reserved commands have no side effects.
                case (command)
                    8'he0: master[14] <= 0;
                    8'he6: master[12] <= 0;
                    8'he7: master[13] <= 0;
                    8'he8: master[14] <= 1;
                    8'hee: master[12] <= 1;
                    8'hef: begin master[13] <= 1; low_byte <= 1; end
                    8'hff: master <= 0;
                    default: begin end
                endcase
            end
        end
    end

    // For valid packed decimal, TOD changes the rollover of the low digit
    // and tens of seconds in counter 1, and applies a 24:00 limit in counter 2.
    function automatic [15:0] next_count(
        input [15:0] current,
        input bit up, bcd,
        input [1:0] tod,
        input [1:0] timer
    );
        logic [3:0] limit, digit;
        logic carry;
        carry = 1;
        for (integer d = 0; d < 4; d = d + 1) begin
            limit = 9;
            if (tod != 0 && timer == 1) begin
                if (d == 0 && tod != 3)
                    limit = tod == 1 ? 4'd4 : 4'd5;
                if (d == 3)
                    limit = 5;
            end
            if (tod != 0 && timer == 2 && d == 1)
                limit = 5;
            digit = current[4*d +: 4];
            if (carry && up) begin
                carry = digit == limit;
                digit = carry ? 4'd0 : digit + 4'd1;
            end else if (carry) begin
                carry = digit == 0;
                digit = carry ? limit : digit - 4'd1;
            end
            next_count[4*d +: 4] = digit;
        end
        if (!bcd)
            next_count = up ? current + 16'd1 : current - 16'd1;
        else if (tod != 0 && timer == 2 && up && current == 16'h2359)
            next_count = 0;
        else if (tod != 0 && timer == 2 && !up && current == 0)
            next_count = 16'h2359;
    endfunction

    assign timebase[0] = f1;
    for (genvar t = 1; t < 5; t = t + 1) begin : g_tap
        assign timebase[t] = master[15] ? scaler[4*t-4 +: 4] >= 4'd5 : scaler[4*t-1];
    end

    function automatic logic route_source(input [3:0] code, input logic zero_source);
        case (code)
            0: route_source = zero_source;
            1: route_source = src[0];
            2: route_source = src[1];
            3: route_source = src[2];
            4: route_source = src[3];
            5: route_source = src[4];
            6: route_source = gate[0];
            7: route_source = gate[1];
            8: route_source = gate[2];
            9: route_source = gate[3];
            10: route_source = gate[4];
            11: route_source = timebase[0];
            12: route_source = timebase[1];
            13: route_source = timebase[2];
            14: route_source = timebase[3];
            default: route_source = timebase[4];
        endcase
    endfunction

    assign fout_source = route_source(master[7:4], f1);
    assign fout_div = master[11:8] == 0 ? 5'd16 : {1'b0, master[11:8]};
    assign fout = rst_n && !master[12] &&
                  (fout_div == 1 ? fout_source : fout_phase < ((fout_div + 5'd1) >> 1));

    always_ff @(posedge clk) begin
        f1_prev <= f1;
        fout_prev <= fout_source;
        scale_bcd <= master[15];
        fout_config <= master[11:4];
        // ASSUMPTION: Start the sampled dividers at a deterministic phase.
        if (!rst_n || master_reset || scale_bcd != master[15])
            scaler <= 0;
        else if (f1 && !f1_prev)
            scaler <= next_count(scaler, 1'b1, master[15], 2'd0, 2'd0);

        if (!rst_n || master_reset)
            fout_phase <= 5'd15;
        else if (master[12] || fout_config != master[11:4])
            fout_phase <= fout_div - 5'd1;
        else if (fout_source && !fout_prev)
            fout_phase <= fout_phase >= fout_div - 5'd1 ? 5'd0 : fout_phase + 5'd1;
    end

    for (genvar n = 0; n < 5; n = n + 1) begin : g_counter
        localparam logic [2:0] NUMBER = 3'(n + 1);
        localparam integer PREV = (n + 4) % 5;
        localparam integer NEXT = (n + 1) % 5;
        localparam logic [1:0] TOD_COUNTER = n < 2 ? 2'(n + 1) : 2'd0;
        wire [15:0] cm = mode[n];
        wire [2:0] gating = cm[15:13];
        wire edge_gate = gating >= 6;
        wire use_gate_reload = cm[7] && cm[6] && gating == 0;
        wire alternate = !cm[7] && cm[6];
        wire retrigger = cm[7] && !cm[6] && gating != 0;
        wire hardware_save = REV_A && (&cm[7:5]) && edge_gate;
        // ASSUMPTION: Reserved mode encodings do not accept hardware counts.
        wire mode_valid = !cm[7] || retrigger || use_gate_reload || hardware_save;
        wire two_tc = alternate || use_gate_reload;
        logic source_level, source_prev, gate_level, gate_prev;
        logic armed, triggered, retrigger_pending, hold_next, second_tc, disarm_pending;
        wire active_gate_edge = gate_level && !gate_prev;
        wire active_source_edge = cm[12] ? !source_level && source_prev
                                        : source_level && !source_prev;
        wire gate_open = gating == 0 || (edge_gate ? triggered : gate_level);
        wire gate_event = armed && active_gate_edge && gating != 0;
        wire reload_hold = use_gate_reload ? gate[n] : alternate && hold_next;
        wire [15:0] tc_reload = reload_hold ? hold_reg[n] : load_reg[n];
        wire selected = command_write && command[n];
        wire arm_cmd = selected && (command[7:5] == 1 || command[7:5] == 3);
        wire load_cmd = selected && (command[7:5] == 2 || command[7:5] == 3);
        wire save_cmd = selected && (command[7:5] == 4 || command[7:5] == 5);
        wire disarm_cmd = selected && (command[7:5] == 4 || command[7:5] == 6);
        wire step_cmd = command_write && command == {5'b11110, NUMBER};
        wire set_toggle = command_write && command == {5'b11101, NUMBER};
        wire clear_toggle = command_write && command == {5'b11100, NUMBER};
        wire [15:0] stepped = next_count(count[n], cm[3], cm[4], master[1:0], TOD_COUNTER);
        wire committed = armed && stepped == 0;
        wire gate_reload = active_source_edge && armed && gate_open && retrigger_pending;
        wire [15:0] software_load = (armed || use_gate_reload) ? tc_reload : load_reg[n];
        wire source_count = active_source_edge && (tc[n] || (armed && mode_valid && gate_open));
        wire advance = step_cmd ||
                       (source_count && !arm_cmd && !disarm_cmd &&
                        (!gate_reload || committed || tc[n])) ||
                       (load_cmd && committed && !tc[n]);
        wire hit_tc = advance && stepped == 0;
        wire load_exit = load_cmd && tc[n];
        wire load_reenters = load_exit &&
                             next_count(software_load, cm[3], cm[4], master[1:0],
                                        TOD_COUNTER) == 0;
        logic compare_enabled, compare_match;

        assign source_level = route_source(cm[11:8], tc[PREV]);
        always_comb begin
            case (gating)
                1: gate_level = tc[PREV];
                2: gate_level = gate[NEXT];
                3: gate_level = gate[PREV];
                default: gate_level = gate[n];
            endcase
            if (!master[13])
                gate_level = gate_level && db_i[n + 8];
            if (gating == 5 || gating == 7)
                gate_level = !gate_level;
        end

        if (n < 2) begin : g_alarm
            assign compare_enabled = master[n+2];
            if (n == 0) begin : g_first
                assign compare_match = count[0] == alarm[0];
            end else begin : g_second
                assign compare_match = count[1] == alarm[1] &&
                   (master[1:0] == 0 || !master[2] || count[0] == alarm[0]);
            end
        end else begin : g_no_alarm
            assign compare_enabled = 0;
            assign compare_match = 0;
        end

        always_comb begin
            // The status mux samples the internal signal before OUT buffering.
            if (compare_enabled)
                status_out[n] = compare_match ^ (cm[2:0] == 0 || cm[2:0] == 5);
            else if (cm[2:0] == 2)
                status_out[n] = output_toggle[n];
            else
                status_out[n] = tc[n] ^ cm[2];

            out_oe[n] = cm[2:0] != 4;
            case (cm[2:0])
                1, 2, 5: out[n] = status_out[n];
                default: out[n] = 0;
            endcase
        end

        always_ff @(posedge clk) begin
            source_prev <= source_level;
            gate_prev <= gate_level;
            if (!rst_n || master_reset) begin
                mode[n] <= 16'h0b00;
                load_reg[n] <= 0;
                hold_reg[n] <= 0;
                armed <= 0;
                triggered <= 0;
                hold_next <= 0;
                second_tc <= 0;
                retrigger_pending <= 0;
                disarm_pending <= 0;
                output_toggle[n] <= 0;
                // ASSUMPTION: Seed counters only on the external reset.
                if (!rst_n) begin
                    count[n] <= 0;
                    tc[n] <= 0;
                end
            end else begin
                if (data_write && group == NUMBER) begin
                    case (element)
                        0: mode[n] <= bus_merge(mode[n]);
                        1: load_reg[n] <= bus_merge(load_reg[n]);
                        default: hold_reg[n] <= bus_merge(hold_reg[n]);
                    endcase
                end

                // ASSUMPTION: A same-sample capture sees the old count. A
                // triggering edge qualifies subsequent source samples.
                if (save_cmd || (gate_event && (retrigger || (hardware_save && triggered))))
                    hold_reg[n] <= count[n];
                if (gate_event && edge_gate)
                    triggered <= 1;
                if (gate_event && retrigger)
                    retrigger_pending <= 1;

                if (load_exit || (tc[n] && advance))
                    output_toggle[n] <= !output_toggle[n];
                if (load_cmd)
                    count[n] <= load_reenters ? tc_reload : software_load;
                else if (gate_reload && !tc[n] && !step_cmd)
                    count[n] <= load_reg[n];
                else if (advance)
                    count[n] <= stepped;

                if ((gate_reload && !step_cmd) || load_cmd)
                    retrigger_pending <= 0;
                if (load_cmd || advance)
                    tc[n] <= hit_tc || load_reenters;

                if (hit_tc || load_reenters) begin
                    count[n] <= tc_reload;
                    if (alternate)
                        hold_next <= !hold_next;
                    if (two_tc)
                        second_tc <= !second_tc;
                    if (!two_tc || second_tc) begin
                        if (edge_gate)
                            triggered <= 0;
                        if (!cm[5])
                            disarm_pending <= 1;
                    end
                end

                if (disarm_cmd || ((advance || load_cmd) && tc[n] && disarm_pending)) begin
                    if (tc[n] && !(advance || load_cmd))
                        disarm_pending <= 1;
                    else begin
                        armed <= 0;
                        triggered <= 0;
                        disarm_pending <= 0;
                        retrigger_pending <= 0;
                    end
                end
                if (arm_cmd) begin
                    armed <= 1;
                    hold_next <= 1;
                    second_tc <= 0;
                    disarm_pending <= 0;
                end
                if (set_toggle || clear_toggle)
                    output_toggle[n] <= set_toggle;
            end
        end
    end

`ifdef FORMAL
    `include "amd_am9513_props.sv"
`endif
endmodule
