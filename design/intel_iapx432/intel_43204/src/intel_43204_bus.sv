// Memory bus (MACD) side of a BIU: sends the requests of its processor, takes the replies,
// answers register requests, and passes interprocessor messages on.
// Sources: 172487-001 pp.4-15, 6-5, 7-7, 9-2, 9-3, B-20 to B-29, F-2 to F-8;
// US 4,480,307 for grants, the pipeline and the read-modify-write queue. J numbers refer
// to spec/spec.md.
module intel_43204_bus (
    input  logic        clk,
    input  logic        init_i,

    // Recovery. stop_i ends everything in progress; quiet_i keeps the bus side still.
    input  logic        stop_i,
    input  logic        quiet_i,
    input  logic        timed_i,
    input  logic        retry_i,           // last clock of the waiting period
    output logic        timer_end_o,

    // Memory bus, including what this node drives
    input  logic [15:0] macd_i,
    input  logic [2:0]  ctl_i,
    input  logic [1:0]  chk_i,
    output logic [15:0] macd_o,
    output logic [2:0]  ctl_o,
    output logic [1:0]  chk_o,
    output logic        mbout_o,           // this module drives the bus
    output logic        parity_bad_o,
    output logic        parity_err_o,      // to be reported

    // Arbiter
    input  logic        rq_i,              // as it has sampled them
    input  logic        cont_i,
    output logic        arb_new_o,
    input  logic        arb_won_i,
    output logic        arb_room_o,
    output logic        active_o,          // this module drives, not its spouse

    // Registers
    input  logic [2:0]  bus_id_i,
    input  logic [5:0]  node_id_i,         // module ID, or logical ID if married
    input  logic [7:0]  processor_id_i,
    input  logic        married_i,
    input  logic        shadow_i,
    input  logic        dis_parity_i,
    input  logic [7:0]  timeout_duration_i,
    output logic [7:0]  timeout_msb_o,
    output logic [1:0]  ipc_set_o,         // global, local

    // Register requests from the memory bus
    output logic        reg_req_o,
    output logic        reg_write_o,
    output logic [4:0]  reg_addr_o,
    output logic [1:0]  reg_be_o,
    output logic [15:0] reg_wdata_o,
    input  logic [15:0] reg_rdata_i,
    output logic        reg_final_o,       // its reply is final (commands act now)
    output logic        reg_final_write_o,
    output logic [4:0]  reg_final_addr_o,
    output logic        test_reply_o,      // Test Detection data is on the bus

    // Request of the processor
    input  logic        req_new_i,
    input  logic        req_load_i,        // with retry_i: the arbiter has a slot for it
    input  logic        req_note_i,
    input  logic [3:0]  req_op_i,
    input  logic [3:0]  req_len_i,
    input  logic [23:0] req_addr_i,
    input  logic        req_ready_i,       // its data will come in time
    output logic [2:0]  tx_word_o,
    input  logic [15:0] tx_data_i,
    output logic        rx_we_o,
    output logic [2:0]  rx_word_o,
    output logic        req_done_o,
    output logic        req_expired_o
);

    localparam logic [15:0] WordAck     = 16'hFFFF;
    localparam logic [15:0] WordRmwAck  = 16'hFFFE;
    localparam logic [15:0] WordLocked  = 16'hFFFC;
    localparam logic [15:0] WordEnqueue = 16'hFFFF;
    localparam logic [3:0]  OpRmwRead   = 4'b0001;
    localparam logic [3:0]  OpRmwWrite  = 4'b0011;
    localparam logic [3:0]  OpRegWrite  = 4'b0101;

    // ---------------------------------------------------------- bus monitor
    logic       req_beat, req_last, accept, may_reply, reply_first, reply_last, timeout_mine;
    logic       may_request, used, req_first, note_first, pop, expire, in_reply, quiet;
    logic [3:0] beat;
    logic [1:0] grants, depth;
    assign quiet = quiet_i || stop_i;
    /* verilator lint_off PINCONNECTEMPTY */
    intel_43205_bus_monitor u_monitor (
`ifdef FORMAL
        .f_mine_o(), .f_state_o(), .f_grants_o(), .f_depth_o(), .f_expire_o(), .f_next_free_o(),
        .f_index_ok_o(), .f_margin_o(), .f_beat_o(), .f_in_request_o(), .f_in_reply_o(),
`endif
        .clk(clk), .init_i(init_i), .quiet_i(quiet), .timed_i(timed_i),
        .timer_end_o(timer_end_o), .macd_i(macd_i), .ctl_i(ctl_i), .chk_i(chk_i), .rq_i(rq_i),
        .cont_i(cont_i), .parity_bad_o(parity_bad_o), .req_beat_o(req_beat), .beat_o(beat),
        .req_last_o(req_last), .accept_i(accept), .may_reply_o(may_reply),
        .reply_first_o(reply_first), .reply_mine_o(), .reply_last_o(reply_last),
        .timeout_mine_o(timeout_mine), .timeout_duration_i(timeout_duration_i),
        .timeout_msb_o(timeout_msb_o), .may_request_o(may_request), .used_o(used),
        .req_first_o(req_first), .note_first_o(note_first), .pop_o(pop), .expire_o(expire),
        .in_reply_o(in_reply), .grants_o(grants), .depth_o(depth));
    /* verilator lint_on PINCONNECTEMPTY */
    assign arb_room_o   = grants != 2'd3;
    assign parity_err_o = parity_bad_o && !dis_parity_i && !init_i && !quiet_i && !mbout_o;

    // -------------------------------------------------------- married pairs
    // ASSUMPTION: J22. The roles change after every message of the module, notifications
    // included. The primary starts, also after an error (pp.6-5, 8-3).
    logic turn;                            // 1: the shadow drives
    assign active_o = !married_i || turn == shadow_i;

    // ------------------------------------------------------ what is being sent
    localparam logic [2:0] TxRequest = 3'd0;
    localparam logic [2:0] TxNote    = 3'd1;
    localparam logic [2:0] TxEnqueue = 3'd2;
    localparam logic [2:0] TxData    = 3'd3; // reply with a register
    localparam logic [2:0] TxAck     = 3'd4;
    logic        tx, tx_last, has_data;
    logic [2:0]  tx_kind;
    logic [3:0]  tx_beat, tx_final;
    logic [15:0] tx_reg;
    logic        tx_test;
    assign has_data = req_op_i[3:1] == 3'b001 || req_op_i == OpRegWrite; // write or RMW write
    assign tx_final = tx_kind != TxRequest ? 4'd0
                    : has_data ? {1'b0, req_len_i[3:1]} + 4'd2 : 4'd1;
    assign tx_last  = tx_beat == tx_final;
    assign tx_word_o = tx_kind == TxNote ? 3'd0 : 3'(tx_beat - 4'd2);
    always_comb begin
        macd_o = '1;
        ctl_o  = 3'b111;
        if (tx) begin
            unique case (tx_kind)
                TxRequest: begin
                    unique case (tx_beat)
                        4'd0:    macd_o = {req_op_i, req_len_i, req_addr_i[23:16]};
                        4'd1:    macd_o = req_addr_i[15:0];
                        default: macd_o = tx_data_i;
                    endcase
                    // 000 says that one clock remains
                    ctl_o = {2'b00, tx_beat + 4'd1 != tx_final};
                end
                TxNote:    begin macd_o = {8'h00, tx_data_i[7:0]}; ctl_o = 3'b100; end
                TxEnqueue: begin macd_o = WordEnqueue; ctl_o = 3'b100; end
                TxData:    begin macd_o = tx_reg; ctl_o = 3'b010; end
                default:   begin macd_o = WordAck; ctl_o = 3'b110; end
            endcase
        end
        chk_o[1] = ^{macd_o[15], macd_o[13], macd_o[11], macd_o[9], macd_o[7], macd_o[5],
                     macd_o[3], macd_o[1], ctl_o[1]};
        chk_o[0] = !(^{macd_o[14], macd_o[12], macd_o[10], macd_o[8], macd_o[6], macd_o[4],
                       macd_o[2], macd_o[0], ctl_o[2], ctl_o[0]});
    end
    assign mbout_o      = tx && active_o;
    assign test_reply_o = tx && tx_test;

    // ----------------------------------------------------- the own request
    localparam logic [2:0] RqIdle   = 3'd0;
    localparam logic [2:0] RqSlot   = 3'd1; // has a slot, or a grant that is not at the head
    localparam logic [2:0] RqSend   = 3'd2;
    localparam logic [2:0] RqReply  = 3'd3;
    localparam logic [2:0] RqQueued = 3'd4; // in the read-modify-write queue
    logic [2:0] rq;
    logic       granted;
    logic [1:0] place;                     // grants of others before this one
    logic       wait_reply;
    logic [1:0] ahead;                     // requests that are answered before this one
    logic       rmw_read, send_start, my_reply;
    assign rmw_read   = req_op_i == OpRmwRead && !req_note_i;
    assign send_start = rq == RqSlot && granted && place == 2'd0 && may_request && req_ready_i
                      && !quiet && !init_i;
    assign my_reply   = wait_reply && ahead == 2'd0 && pop;

    // The read-modify-write queue, alike in every BIU (US 4,480,307). The first one in it has
    // the lock or is asking for it, and the others wait. A release calls up the next one.
    // ASSUMPTION: J7. A read enters the queue when it appears on the bus, and one that finds
    // others there sends RMW Enqueue instead. So all buses lock in the order of the grants;
    // otherwise two accesses over two buses could block each other for ever.
    logic [5:0] queue_len, queue_pos;
    logic       head_locked;               // its read has been answered
    logic       my_turn;
    logic [3:0] is_lock, is_unlock;        // of the unanswered requests, oldest in bit 0
    logic       read_seen, enter, leave, refused, called, called1, my_entry;
    logic [5:0] entry_pos;
    assign read_seen = req_first && macd_i[15:12] == OpRmwRead;
    assign enter     = (note_first && macd_i == WordEnqueue) || (read_seen && queue_len == 6'd0);
    // "Locked" to the first one means that a lock is left from before a recovery. Its owner
    // gets a place in front.
    assign refused   = reply_first && is_lock[0] && ctl_i == 3'b110 && macd_i == WordLocked;
    // ASSUMPTION: J37. A timeout ends an access like an answer.
    assign leave     = queue_len != 6'd0
                     && ((reply_first && ctl_i == 3'b110 && macd_i == WordRmwAck && head_locked)
                         || (expire && (is_lock[0] || (is_unlock[0] && head_locked))));
    assign my_entry  = tx && enter;
    assign entry_pos = queue_len - {5'd0, leave};
    assign called    = (rq == RqQueued && leave && queue_pos == 6'd1)
                     || (my_entry && tx_kind == TxEnqueue && entry_pos == 6'd0);
    logic       join_queue;
    assign join_queue = rmw_read && !my_turn && queue_len != 6'd0;

    // Everything is used two clocks after its end, when an error report would have come (p.7-7).
    logic       get, get1, get2, note_own, note_own1, note_own2;
    logic       reply_final, note_final;
    assign reply_final   = get2 && !stop_i;
    assign note_final    = note_own2 && !stop_i;
    assign req_done_o    = reply_final || note_final;
    assign req_expired_o = my_reply && expire && !stop_i;
    // The arbiter works on the falling edge of CLKA, when the pins of the bus and of the
    // report lines carry nothing valid. So it gets nothing that depends on them directly.
    // In the clock of stop_i a request may still reach it; it is flushed one clock later.
    assign arb_new_o     = req_new_i || called1;
    assign rx_we_o       = in_reply && (get || my_reply) && ctl_i[2:1] == 2'b01 && beat < 4'd8;
    assign rx_word_o     = beat[2:0];

    // --------------------------------------------- register requests from the bus
    logic [15:0] header, low_addr, addr_now;
    logic        bad_beat, for_me;
    assign addr_now = (beat == 4'd1) ? macd_i : low_addr;
    // ASSUMPTION: K34 of the 43205. The reserved address bits are ignored.
    assign for_me   = header[15:13] == 3'b010 && header[7:5] == 3'b111
                    && addr_now[9:7] == bus_id_i && addr_now[6:1] == node_id_i;
    assign accept   = for_me && !bad_beat && !parity_err_o;
    // At most three requests can wait on the bus, so four places are enough.
    logic [3:0]  e_write, e_two, e_odd;
    logic [19:0] e_reg;
    logic [63:0] e_data;
    logic [1:0]  wr, ready, rd;
    logic [1:0]  settle;
    logic        reply_start, reading, note_busy;
    logic        ack1, ack2, sending_reply, wait_write;
    logic [1:0]  ack_idx;
    // A write is carried out when its reply is final. A read waits for that, and for a
    // message that is still on its way into the IPC register (ledger J38).
    assign wait_write  = sending_reply || ack1 || ack2;
    assign reply_start = may_reply && !tx && rd != ready && !wait_write && !note_busy
                       && !quiet && !init_i;
    assign reading     = reply_start && !e_write[rd];
    assign reg_final_o = ack2 && !stop_i;
    assign reg_final_write_o = e_write[ack_idx];
    assign reg_final_addr_o  = e_reg[5'({ack_idx, 2'b00}) + 5'(ack_idx) +: 5];
    logic [1:0]  e;
    assign e           = reg_final_o ? ack_idx : rd;
    assign reg_req_o   = reading || (reg_final_o && e_write[ack_idx]);
    assign reg_write_o = reg_final_o;
    assign reg_addr_o  = e_reg[5'({e, 2'b00}) + 5'(e) +: 5];
    assign reg_be_o    = e_two[e] ? 2'b11 : {e_odd[e], !e_odd[e]};
    assign reg_wdata_o = e_two[e] ? e_data[{e, 4'd0} +: 16] : {2{e_data[{e, 4'd0} +: 8]}};

    // ---------------------------------------------- interprocessor messages
    logic       note1, note2, note_ipc;
    logic [7:0] note_id, note_id1, note_id2; // messages can come every two clocks
    assign note_busy  = note_first || note1 || note2 || note_ipc;
    assign ipc_set_o  = !(note2 && !stop_i) ? 2'b00
                      : {note_id2 == 8'd0, note_id2 != 8'd0 && note_id2 == processor_id_i};

    always_ff @(posedge clk) begin
        // Own request
        if (arb_won_i) begin
            granted <= 1'b1;
            place   <= grants - {1'b0, used};
        end else if (used && place != 2'd0) begin
            place <= place - 2'd1;
        end
        if (send_start) begin
            tx      <= 1'b1;
            tx_beat <= 4'd0;
            tx_test <= 1'b0;
            tx_kind <= req_note_i ? TxNote : join_queue ? TxEnqueue : TxRequest;
            rq      <= RqSend;
            granted <= 1'b0;
        end
        if (tx) begin
            tx_beat <= tx_beat + 4'd1;
            if (tx_last) begin
                tx   <= 1'b0;
                turn <= !turn;
                if (tx_kind == TxRequest) rq <= RqReply;
            end
        end
        if (tx && tx_beat == 4'd0 && tx_kind == TxRequest) begin
            wait_reply <= 1'b1;
            ahead      <= depth - {1'b0, pop};
            my_turn    <= 1'b0;
        end else if (wait_reply && pop) begin
            if (ahead == 2'd0) wait_reply <= 1'b0;
            else ahead <= ahead - 2'd1;
        end
        if (my_reply && reply_first) begin
            get <= !refused;
            if (refused) rq <= RqQueued;
        end
        if (get && reply_last) get <= 1'b0;
        get1 <= get && reply_last;
        get2 <= get1;
        note_own  <= tx && tx_kind == TxNote;
        note_own1 <= note_own;
        note_own2 <= note_own1;
        if (req_done_o || req_expired_o) rq <= RqIdle;

        // Read-modify-write queue
        for (int i = 0; i < 4; i++) begin
            if (pop) {is_lock[i], is_unlock[i]} <= i == 3 ? 2'b00 : {is_lock[2'(i + 1)], is_unlock[2'(i + 1)]};
            if (req_first && 2'(i) == depth - {1'b0, pop})
                {is_lock[i], is_unlock[i]} <= {read_seen, macd_i[15:12] == OpRmwWrite};
        end
        queue_len <= entry_pos + {5'd0, enter} + {5'd0, refused};
        if (my_entry) queue_pos <= entry_pos;
        else queue_pos <= queue_pos - {5'd0, leave} + {5'd0, refused};
        if (my_entry && tx_kind == TxEnqueue) rq <= RqQueued;
        if (leave) head_locked <= 1'b0;
        else if (reply_first && is_lock[0]) head_locked <= 1'b1;
        called1 <= called;
        if (called1) my_turn <= 1'b1;
        if (req_new_i || retry_i) my_turn <= 1'b0;
        // A new request, or one that has been called up
        if (arb_new_o || (retry_i && req_load_i)) begin
            rq      <= RqSlot;
            granted <= 1'b0;
        end

        // Register requests
        if (req_beat && beat == 4'd0) begin
            header   <= macd_i;
            bad_beat <= parity_err_o;
        end else if (parity_err_o) begin
            bad_beat <= 1'b1;
        end
        if (beat == 4'd1) low_addr <= macd_i;
        if (req_last && accept) begin
            e_write[wr] <= header[12];
            e_two[wr]   <= header[8];
            e_odd[wr]   <= addr_now[0];
            e_reg[5'({wr, 2'b00}) + 5'(wr) +: 5] <= addr_now[14:10];
            e_data[{wr, 4'd0} +: 16] <= macd_i;
            wr <= wr + 2'd1;
        end
        settle <= {settle[0], req_last && accept};
        if (settle[1]) ready <= ready + 2'd1;
        if (reply_start) begin
            tx      <= 1'b1;
            tx_beat <= 4'd0;
            tx_kind <= e_write[rd] ? TxAck : TxData;
            tx_test <= !e_write[rd] && reg_addr_o == 5'h1B;
            tx_reg  <= e_two[rd] ? reg_rdata_i : {8'hFF, e_odd[rd] ? reg_rdata_i[15:8] : reg_rdata_i[7:0]};
            ack_idx <= rd;
            sending_reply <= 1'b1;
        end
        // ASSUMPTION: J38. A register request that times out is dropped.
        if (reply_start || timeout_mine) rd <= rd + 2'd1;
        // One clock of reply, one that belongs to it, and two more
        if (sending_reply && !tx) sending_reply <= 1'b0;
        ack1 <= sending_reply && !tx;
        ack2 <= ack1;

        // Messages
        if (note_first) note_id <= macd_i[7:0];
        note_ipc <= note_first && macd_i[15:8] == 8'h00;
        note1    <= note_ipc;
        note_id1 <= note_id;
        note_id2 <= note_id1;
        note2    <= note1;

        if (init_i || quiet) begin
            {tx, granted, wait_reply, get, get1, get2, note_own, note_own1, note_own2} <= '0;
            {note_ipc, note1, note2, sending_reply, ack1, ack2, settle} <= '0;
            {wr, ready, rd} <= '0;
            called1     <= 1'b0;
            queue_len   <= '0;
            head_locked <= 1'b0;
            turn      <= 1'b0;
            if (!(retry_i && req_load_i)) rq <= RqIdle;
        end
        if (!married_i) turn <= 1'b0;
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, req_first, header[11:9], header[4:0], addr_now[15]};

endmodule
