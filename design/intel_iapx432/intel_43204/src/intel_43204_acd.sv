// Processor bus (ACD) side of one BIU: follows every access of its processor, serves its
// own part and hands requests to the memory bus side.
// Sources: 171873-001 Figures 11 to 17, Tables 1 to 3; 210963-001 pp.14, 15, 23, 24;
// 172487-001 pp.6-11, 6-12, 8-3 to 8-5, 9-2 to 9-4. J numbers refer to spec/spec.md.
//
// Outputs named *_next belong to the next clock: the pads send them out between two
// rising edges of CLKA. ICS is a wired line. Any BIU can pull it low, and none can hold
// it high. It means "stretch" before a transfer, "no error" after the last one, and
// "message waiting" elsewhere.
//
// Every BIU of the module keeps the address and the write data of each access, because a
// bus may take over the part of another one during recovery (p.8-3).
module intel_43204_acd (
    input  logic        clk,
    input  logic        init_i,

    // Processor bus
    input  logic [15:0] acd_i,
    input  logic        prq_i,
    input  logic        ics_i,             // level of the pin
    output logic        ics_low_next_o,
    output logic [15:0] acd_next_o,
    output logic [1:0]  acd_oe_next_o,     // for each byte

    // Between the BIUs of the module, active high. The inputs include our own outputs.
    input  logic        mmal_i,
    input  logic        mmah_i,
    output logic        mmal_o,
    output logic        mmah_o,

    // Phases
    input  logic        open_i,            // requests can start now
    input  logic        hold_i,            // waiting period: all accesses are stretched
    input  logic        retry_i,           // its last clock
    input  logic        stop_i,            // an error report has cut off the memory bus
    input  logic        module_failed_i,   // one clock: failed for good, without a spouse

    // Registers
    input  logic [2:0]  bus_id_i,
    input  logic [5:0]  node_id_i,         // module ID, or logical ID if married
    input  logic [3:0]  bus_state_i,
    input  logic        disable_i,
    input  logic [2:0]  mask_i,
    input  logic [7:0]  mem_start_i,
    input  logic [7:0]  mem_end_i,
    input  logic        dis_retry_i,
    input  logic        diag_mode_i,       // Diagnostic bit 4
    input  logic        bad_access_i,      // Diagnostic bit 6
    output logic        bad_access_o,      // set it
    input  logic [2:0]  ipc_i,
    input  logic [2:0]  ipc_set_i,         // messages coming in
    output logic [2:0]  ipc_clear_o,

    // Direct register access
    output logic        reg_req_o,
    output logic        reg_write_o,
    output logic [4:0]  reg_addr_o,
    output logic [1:0]  reg_be_o,
    output logic [15:0] reg_wdata_o,
    input  logic        reg_grant_i,
    input  logic [15:0] reg_rdata_i,

    // Memory bus request. The fields hold from req_new_o until the answer.
    output logic        req_new_o,
    output logic        req_first_o,       // with retry_i: in the first slot
    output logic        req_second_o,      // in the second one
    output logic        req_note_o,        // interprocessor message, not a request
    output logic [3:0]  req_op_o,
    output logic [3:0]  req_len_o,         // bytes - 1
    output logic [23:0] req_addr_o,
    output logic        req_ready_o,       // the message may start in the next clock
    input  logic [2:0]  tx_word_i,
    output logic [15:0] tx_data_o,
    input  logic        rx_we_i,
    input  logic [2:0]  rx_word_i,
    input  logic [15:0] rx_data_i,
    input  logic        req_done_i,        // final answer
    input  logic        req_expired_i      // no answer
);

    localparam logic [2:0] KindNone  = 3'd0;
    localparam logic [2:0] KindMem   = 3'd1;
    localparam logic [2:0] KindNode  = 3'd2;
    localparam logic [2:0] KindOwn   = 3'd3;
    localparam logic [2:0] KindLocal = 3'd4;
    localparam logic [2:0] KindForce = 3'd5; // Force Bad ECC after a failure

    // ------------------------------------------------ states of the processor
    localparam logic [1:0] StIdle = 2'd0;  // Ti, T1, Tv, Tvo
    localparam logic [1:0] StT2   = 2'd1;
    localparam logic [1:0] StData = 2'd2;  // T3, Tw
    logic [1:0]  state;
    logic [15:0] spec;                     // access word
    logic [15:0] high_addr;
    logic [3:0]  count, last_count, next_count;
    logic        captured;                 // the write data of the last transfer is here
    logic        is_write, is_rmw, xfer, at_last, begin_data, data_next;
    assign is_write   = spec[14];
    assign is_rmw     = spec[13] && !spec[15];
    assign xfer       = state == StData && ics_i;
    assign at_last    = count == last_count;
    assign begin_data = state == StT2 && !prq_i;
    assign next_count = begin_data ? 4'd0 : count + {3'd0, xfer};
    assign data_next  = begin_data || (state == StData && !(xfer && at_last));
    always_comb begin
        unique case (spec[12:10])
            3'd0, 3'd1: last_count = 4'd0;
            3'd2:       last_count = 4'd1;
            3'd3:       last_count = 4'd2;
            3'd4:       last_count = 4'd3;
            3'd5:       last_count = 4'd4;
            3'd6:       last_count = 4'd7;
            3'd7:       last_count = 4'd15;
        endcase
    end

    // -------------------------------------------------------- our own part
    logic [23:0] map_addr, map_bus_addr;
    logic [2:0]  map_kind, map_skip;
    logic        map_answer, map_low, map_high, map_shift;
    logic [4:0]  map_bytes, map_reg;
    logic [1:0]  map_be;
    assign map_addr = {state == StT2 ? acd_i : high_addr, spec[7:0]};
    /* verilator lint_off PINCONNECTEMPTY */
    intel_43204_access_map u_map (
        .other_i(spec[15]), .length_i(spec[12:10]), .modifier_i(spec[9:8]), .addr_i(map_addr),
        .bus_id_i(bus_id_i), .bus_state_i(bus_state_i), .disable_i(disable_i), .mask_i(mask_i),
        .mem_start_i(mem_start_i), .mem_end_i(mem_end_i), .kind_o(map_kind),
        .answer_o(map_answer), .low_o(map_low), .high_o(map_high), .bus_addr_o(map_bus_addr),
        .bus_bytes_o(map_bytes), .skip_o(map_skip), .shift_o(map_shift), .reg_o(map_reg),
        .reg_module_o(), .reg_be_o(map_be));
    /* verilator lint_on PINCONNECTEMPTY */

    logic [2:0]  kind;
    logic        answer, low, high, over_bus, ipc_reg;
    logic [23:0] bus_addr;
    logic [4:0]  bytes;                    // of our part
    logic [3:0]  start;                    // its first byte within the access
    logic [4:0]  reg_no;
    logic [1:0]  be;
    logic        ready, failed, asked;

    // What the memory bus is needed for. ASSUMPTION: J33. While requests are disabled an
    // N-local access does nothing, and the IPC register is used without the bus.
    logic        map_ipc, map_over_bus, map_blocked;
    assign map_ipc      = map_kind == KindLocal && map_reg == 5'h0C;
    assign map_blocked  = map_kind == KindNode && (disable_i || bad_access_i);
    assign map_over_bus = map_kind == KindMem || (map_kind == KindNode && !map_blocked)
                        || (map_ipc && !disable_i);

    // ------------------------------------------------ accesses over two buses
    // MMAL is low for the first part and MMAH for the second. Both BIUs, and all others,
    // follow them. When both are released, one more clock shows whether a part failed.
    // ASSUMPTION: J34. For the IPC register bus 0 uses MMAL and bus 2 MMAH.
    localparam logic [1:0] MmaNone  = 2'd0;
    localparam logic [1:0] MmaLook  = 2'd1; // the lines are valid for the first time
    localparam logic [1:0] MmaOn    = 2'd2;
    localparam logic [1:0] MmaCheck = 2'd3;
    logic [1:0]  mma;
    logic        low_on, high_on, low_done, high_done, missing;
    logic        two_buses, map_two;       // our part is not the whole access
    logic        waiting, part_failed;     // for the answer to our part
    logic        undone;                   // our part ended without being carried out
    assign map_two = (map_kind == KindMem && (map_low != map_high)) || (map_ipc && map_over_bus);

    logic map_is_low, map_is_high, map_mine_done, map_other_done;
    assign map_is_low     = map_two && (map_ipc ? bus_id_i == 3'd0 : map_low);
    assign map_is_high    = map_two && (map_ipc ? bus_id_i != 3'd0 : map_high);
    assign map_mine_done  = ((map_is_low && low_done) || (map_is_high && high_done)) && !undone;
    assign map_other_done = (map_is_low && high_done) || (map_is_high && low_done);

    // --------------------------------------------------------------- requests
    logic plain;                           // this half has been done: lock no more (p.8-5)
    logic is_force, first_group, again;
    assign is_force    = kind == KindForce;
    assign req_new_o = !asked && over_bus && !ready && open_i && !init_i;
    // Everything unfinished is repeated, in the first or the second slot (p.8-4). A read
    // with a transfer behind it is finished, whoever serves it.
    assign again       = retry_i && state == StData && !ready && (is_write || count == 4'd0);
    assign first_group = is_force || is_write
                       || (is_rmw && map_other_done && !map_mine_done);
    assign req_first_o  = again && (is_force || map_over_bus) && first_group;
    assign req_second_o = again && !is_force && map_over_bus && !first_group;

    assign req_note_o = ipc_reg && is_write;
    assign req_len_o  = ipc_reg || kind == KindNode ? {3'b0, bytes[1]} : 4'(bytes - 5'd1);
    // Both BIUs read their IPC register over the bus, so that both see the messages before
    // and after the read in one order (p.9-3).
    assign req_addr_o = ipc_reg ? {3'b111, 6'd0, 5'h0C, bus_id_i, node_id_i, be == 2'b10} : bus_addr;
    always_comb begin
        unique case (kind)
            KindForce: req_op_o = 4'b1010;
            KindMem:   req_op_o = {2'b00, is_write, is_rmw && !plain};
            default:   req_op_o = {3'b010, is_write};
        endcase
    end

    // ------------------------------------------------------------------ data
    // The buffer holds the access as the processor sees it. Our part starts at "start".
    logic [127:0] data;
    always_comb begin
        for (int b = 0; b < 2; b++) begin
            logic [4:0] n;
            n = {1'b0, tx_word_i, b[0]};
            tx_data_o[8*b +: 8] = n < bytes ? data[{4'(n[3:0] + start), 3'd0} +: 8] : 8'hFF;
        end
    end

    // The first data word leaves three clocks after the grant is taken up, and the processor
    // delivers one word in each clock. The second part of an access starts late in it.
    assign req_ready_o = !is_write || is_force
                       || (state == StData && {1'b0, count} + 5'd2 >= {2'b0, start[3:1]} + {4'b0, start[0]});

    assign reg_req_o   = state == StData && (kind == KindOwn || (kind == KindLocal && !over_bus))
                       && !ready && captured && !hold_i && !init_i;
    assign reg_write_o = is_write;
    assign reg_addr_o  = reg_no;
    assign reg_be_o    = be;
    assign reg_wdata_o = be == 2'b11 ? data[15:0] : {2{data[7:0]}};
    logic [15:0] narrow;
    assign narrow = be == 2'b10 ? {8'hFF, reg_rdata_i[15:8]} : reg_rdata_i;

    // The bit that the processor gets to know about is cleared, the highest first. Both
    // copies wait until both buses have carried out the read: if an error report comes
    // between the two, the read is repeated. A message after the read stays.
    logic       ipc_read_done;             // bit 0 of the data is bit 0 of the register, or 0
    logic [2:0] ipc_seen, ipc_again;
    logic [2:1] data_top;                  // of the value that the processor reads
    assign data_top    = over_bus ? data[2:1] : narrow[2:1];
    assign ipc_read_done = ipc_reg && !is_write
                         && (over_bus ? mma == MmaCheck : reg_req_o && reg_grant_i);
    assign ipc_seen    = over_bus ? data[2:0] & ~ipc_again : narrow[2:0];
    assign ipc_clear_o = !ipc_read_done ? 3'b000
                       : data_top[2] ? {ipc_seen[2], 2'b00}
                       : data_top[1] ? {1'b0, ipc_seen[1], 1'b0} : {2'b00, ipc_seen[0]};
    always_ff @(posedge clk) ipc_again <= rx_we_i ? 3'b000 : ipc_again | ipc_set_i;

    // -------------------------------------------------------------------- ICS
    logic decided_next, serves, ipc_gap, ipc_now;
    // The first transfer of a read, and the last one of a write, need the answer.
    assign decided_next = is_write ? next_count != last_count : next_count != 4'd0;
    assign serves       = begin_data ? map_answer : answer;
    // ASSUMPTION: J35. The BIU that answers for the IPC register also signals messages.
    logic answers_ipc;
    assign answers_ipc  = (bus_id_i == 3'd0 && bus_state_i[0]) || (bus_id_i == 3'd2 && bus_state_i[1]);
    assign ipc_now      = |ipc_i && answers_ipc && !ipc_gap;
    always_comb begin
        if (init_i)            ics_low_next_o = 1'b0;
        else if (data_next)    ics_low_next_o = !decided_next && (hold_i || (serves && (begin_data || !ready)));
        else if (state == StData) ics_low_next_o = answer && ready && !failed;
        else                   ics_low_next_o = ipc_now;
    end

    always_comb begin
        for (int b = 0; b < 2; b++) begin
            logic [4:0] n;
            n = {next_count, b[0]};
            acd_next_o[8*b +: 8] = data[{n[3:0], 3'd0} +: 8];
            acd_oe_next_o[b]     = data_next && !begin_data && !is_write && answer && ready
                                 && !failed && !init_i && n >= {1'b0, start}
                                 && n < {1'b0, start} + bytes;
        end
    end

    // N-local accesses never hang and never give a bus error (p.9-2).
    logic expired_error;
    assign expired_error = req_expired_i && kind != KindNode && !diag_mode_i;
    assign bad_access_o  = (req_expired_i && kind == KindNode)
                         || (state == StData && kind == KindNode && !over_bus && !ready);

    logic load_map, cut, answered, make_force, both_released;
    assign load_map = begin_data || (again && !is_force);
    // ASSUMPTION: J36. With retry disabled an access ends when the report cuts it off,
    // without a bus error: it "possibly returns corrupted data" (p.10-5).
    assign cut      = stop_i && dis_retry_i && waiting;
    assign answered = req_done_i || req_expired_i || cut;
    // The other half will never be written, so ours must not be read any more (p.9-4).
    assign make_force = module_failed_i && state == StData && is_write
                      && kind == KindMem && two_buses && !ready && !undone
                      && ((low && low_done && !high_done) || (high && high_done && !low_done));
    assign both_released = mma == MmaOn && !mmal_i && !mmah_i;

    always_ff @(posedge clk) begin
        // Follow the processor
        unique case (state)
            StIdle: if (prq_i) begin
                spec  <= acd_i;
                state <= StT2;
            end
            StT2: begin
                state     <= prq_i ? StIdle : StData;
                high_addr <= acd_i;
                count     <= 4'd0;
                captured  <= 1'b0;
            end
            StData: begin
                count    <= next_count;
                captured <= 1'b1;
                if (xfer && at_last) state <= StIdle;
            end
            default: state <= StIdle;
        endcase

        // A second message shows only if ICS was high in between (171873-001 p.14).
        if (state == StIdle) ipc_gap <= 1'b0;
        if (xfer && at_last && ipc_reg && !is_write) ipc_gap <= 1'b1;

        // Our part, found when the address is complete and again before a retry
        if (load_map) begin
            kind      <= map_kind;
            answer    <= map_answer;
            low       <= map_is_low;
            high      <= map_is_high;
            over_bus  <= map_over_bus;
            ipc_reg   <= map_ipc;
            two_buses <= map_two;
            bus_addr  <= map_kind == KindMem ? map_bus_addr : map_addr;
            bytes     <= map_kind == KindMem ? map_bytes : map_be == 2'b11 ? 5'd2 : 5'd1;
            start     <= map_kind == KindMem ? {map_skip, map_shift} : 4'd0;
            reg_no    <= map_reg;
            be        <= map_be;
            plain     <= !begin_data && map_mine_done;
            failed    <= 1'b0;
        end
        if (begin_data) begin
            ready <= 1'b0;
            {low_done, high_done} <= 2'b00;
        end

        if (begin_data) asked <= 1'b0;
        else if ((req_new_o && !stop_i) || again) asked <= 1'b1;
        if ((req_new_o && !stop_i) || req_first_o || req_second_o) waiting <= 1'b1;
        else if (answered) waiting <= 1'b0;

        // The answer from the memory bus
        if (answered) begin
            if (two_buses) begin
                part_failed <= expired_error;
                undone      <= !req_done_i;
            end else begin
                ready  <= 1'b1;
                failed <= expired_error || is_force;
            end
        end

        // The two lines, and what they say
        if (answered || make_force) {mmal_o, mmah_o} <= 2'b00;
        if (mma == MmaCheck) {mmal_o, mmah_o} <= 2'b00;
        if (both_released) {mmal_o, mmah_o} <= {2{part_failed && two_buses}} & {low, high};
        if (load_map) {mmal_o, mmah_o} <= {map_is_low, map_is_high};
        unique case (mma)
            MmaLook: begin
                {low_on, high_on} <= {mmal_i, mmah_i};
                missing <= two_buses && !ipc_reg && !(mmal_i && mmah_i);
                mma     <= (mmal_i || mmah_i) ? MmaOn : MmaNone;
            end
            MmaOn: begin
                if (low_on && !mmal_i) low_done <= 1'b1;
                if (high_on && !mmah_i) high_done <= 1'b1;
                if (both_released) mma <= MmaCheck;
            end
            MmaCheck: begin
                mma <= MmaNone;
                if (two_buses) begin
                    ready  <= 1'b1;
                    failed <= mmal_i || mmah_i || missing;
                end
            end
            default: ;
        endcase
        if (load_map) mma <= MmaLook;
        if (load_map) {part_failed, undone} <= 2'b00;
        // Its line was released all the same.
        if (load_map && undone) begin
            if (low) low_done <= 1'b0;
            if (high) high_done <= 1'b0;
        end

        // Registers of this BIU, and N-local accesses that are not carried out
        if (reg_req_o && reg_grant_i) ready <= 1'b1;
        if (state == StData && kind == KindNode && !over_bus) ready <= 1'b1;

        if (make_force) begin
            kind      <= KindForce;
            two_buses <= 1'b0;
            mma       <= MmaNone;
        end

        // The access is over
        if (xfer && at_last) begin
            kind   <= KindNone;
            answer <= 1'b0;
            {over_bus, ipc_reg} <= 2'b00;
        end

        if (init_i) begin
            state <= StIdle;
            kind  <= KindNone;
            mma   <= MmaNone;
            {mmal_o, mmah_o, answer, over_bus, ipc_reg, two_buses, waiting, ipc_gap} <= '0;
        end
    end

    // Data from the processor, from the memory bus or from a register
    always_ff @(posedge clk) begin
        if (state == StData && is_write && !count[3]) begin
            data[{count[2:0], 4'd0} +: 16] <= acd_i;
        end else if (reg_req_o) begin
            data[15:0] <= narrow;
        end else if (rx_we_i) begin
            for (int b = 0; b < 2; b++)
                if ({1'b0, rx_word_i, b[0]} < bytes)
                    data[{4'({rx_word_i, b[0]} + start), 3'd0} +: 8] <= rx_data_i[8*b +: 8];
        end
    end

endmodule
