// Properties of the 43205 memory bus side, by induction. The other nodes may
// send anything at any time that the bus rules allow (US 4,480,307): a request or
// notification with a grant and room in the pipeline, a reply when the oldest
// request is theirs and no grant waits or the pipeline is full. An error report may stop
// everything in any clock; all nodes then start again with an empty record. Any register
// write may turn Married on or off, so no property relies on the turns being in step.
module intel_43205_bus_props (
    input logic         clk,
    input logic         init, grant, other_request, other_reply,
    input logic [15:0]  other_macd,
    input logic [2:0]   other_ctl,
    input logic [1:0]   other_chk,
    input logic         mem_on, dis_parity, staging, married, shadow, stop, quiet, timed,
    input logic [15:0]  reg_rdata,
    input logic         cmd_busy, cmd_reply_valid, acc_start, acc_result, acc_done,
    input logic [31:0]  rd_raw, rd_data
);

    logic [15:0] macd_o;
    logic [2:0]  ctl_o, ctl;
    logic [1:0]  chk_o, state, grants, depth;
    logic        drive, parity_bad, parity_err, reg_req, reg_write, cmd_taken, acc_req, locked;
    logic [7:0]  timeout_msb;
    logic [4:0]  reg_addr;
    logic [1:0]  reg_be;
    logic [15:0] reg_wdata;
    logic [2:0]  acc_kind, live;
    logic [19:0] acc_addr;
    logic [3:0]  acc_be, mine, tx_beat, beat;
    logic [31:0] acc_wdata;
    logic        expire, next_free, index_ok, queue_ok, tx, tx_last, locked_ok, partner, in_request,
                 running, timer_end, reg_final, reg_final_write, reg_final_data0, test_reply,
                 answered, halt;
    logic [4:0]  reg_final_addr;
    assign halt = stop || (reg_final && reg_final_write && reg_final_addr == 5'h17);

    logic other_on = 1'b0;                 // another node drives the bus
    logic other_first = 1'b0, other_is_reply = 1'b0;
    assign ctl = drive ? ctl_o : other_on ? other_ctl : 3'b111;

    intel_43205_bus dut (
        .f_live_o(live), .f_mine_o(mine), .f_state_o(state), .f_grants_o(grants),
        .f_depth_o(depth), .f_expire_o(expire), .f_next_free_o(next_free),
        .f_index_ok_o(index_ok), .f_beat_o(beat), .f_in_request_o(in_request), .f_queue_ok_o(queue_ok), .f_tx_o(tx), .f_tx_beat_o(tx_beat),
        .f_tx_last_o(tx_last), .f_locked_ok_o(locked_ok), .f_partner_o(partner),
        .f_running_o(running), .stop_i(stop), .quiet_i(quiet), .timed_i(timed),
        .timer_end_o(timer_end), .married_i(married), .shadow_i(shadow), .reg_final_o(reg_final),
        .reg_final_write_o(reg_final_write), .reg_final_addr_o(reg_final_addr),
        .reg_final_data0_o(reg_final_data0), .test_reply_o(test_reply), .answered_o(answered),
        .clk(clk), .init_i(init), .macd_i(drive ? macd_o : other_on ? other_macd : 16'hFFFF),
        .ctl_i(ctl), .chk_i(drive ? chk_o : other_on ? other_chk : 2'b11), .rq_i(grant),
        .cont_i(1'b0), .macd_o(macd_o), .ctl_o(ctl_o), .chk_o(chk_o), .mbout_o(drive),
        .parity_bad_o(parity_bad), .parity_err_o(parity_err), .module_id_i(6'd5),
        .bus_id_i(3'd1), .mem_on_i(mem_on), .mem_start_i(8'h20), .mem_end_i(8'h3F),
        .dis_parity_i(dis_parity), .staging_i(staging), .timeout_duration_i(8'd0),
        .timeout_msb_o(timeout_msb), .reg_req_o(reg_req), .reg_write_o(reg_write),
        .reg_addr_o(reg_addr), .reg_be_o(reg_be), .reg_wdata_o(reg_wdata),
        .reg_rdata_i(reg_rdata), .cmd_busy_i(cmd_busy), .cmd_reply_valid_i(cmd_reply_valid),
        .cmd_reply_data_i(reg_rdata), .cmd_reply_taken_o(cmd_taken), .acc_req_o(acc_req),
        .acc_kind_o(acc_kind), .acc_addr_o(acc_addr), .acc_be_o(acc_be),
        .acc_wdata_o(acc_wdata), .acc_start_i(acc_start), .acc_result_i(acc_result),
        .acc_done_i(acc_done), .rd_raw_i(rd_raw), .rd_data_i(rd_data), .locked_o(locked));

    // The other nodes. A message ends with the clock after a code whose bit 0 is 0.
    logic started = 1'b0;
    logic [3:0] length = 4'd0;
    logic       halted = 1'b0, may_run_free = 1'b1;
    always @(posedge clk) begin
        started <= 1'b1;
        assume (started || init);
        // The quiet phase follows a report, and nobody uses the bus in it.
        halted <= halt || (halted && quiet);
        assume (!quiet || halted);
        assume (!(quiet && (grant || other_request || other_reply)));
        // An interval is measured to its end, unless a report breaks it off or ends in it.
        may_run_free <= !timed || timer_end || halt || init;
        assume (timed || may_run_free || quiet);
        assume (!(grant && grants == 2'd3));
        assume (!(other_request && other_reply));
        assume (!other_request || (next_free && grants != 2'd0 && depth != 2'd3));
        assume (!other_reply || (next_free && depth != 2'd0 && (!mine[0] || partner) && !expire
                                 && (grants == 2'd0 || depth == 2'd3)));
        // Nobody answers a request that is still arriving (p.7-7).
        assume (!(other_reply && state == 2'd2 && in_request && depth == 2'd1));
        other_first    <= !init && !halt && (other_request || other_reply);
        other_is_reply <= other_reply;
        other_on       <= !init && !halt && (other_request || other_reply
                                    || (other_on && state != 2'd2));
        if (other_first) begin
            if (other_is_reply) assume (other_ctl[2:1] == 2'b01 || other_ctl == 3'b110);
            else assume (other_ctl[2:1] == 2'b00 || other_ctl == 3'b100);
        end else if (state == 2'd1) begin
            assume (other_ctl != 3'b111 && other_ctl != 3'b101);
            // The longest message has 10 clocks (Table F-1).
            assume (length < 4'd8 || !other_ctl[0]);
        end
        length <= other_first ? 4'd1 : (length == 4'd15 ? length : length + 4'd1);
        assume (!acc_start || acc_req);
    end

    always @(posedge clk) begin
        if (started) begin
            assert (index_ok && queue_ok);
            if (other_on && !other_first) assert (length == beat && length != 4'd0 && (length <= 4'd8 || state == 2'd2));
            // Never two drivers.
            assert (!(drive && other_on));
            assert (!(tx && !drive));
            if (state != 2'd0) assert (drive || other_on || tx_beat == 4'd1);
            if (state != 2'd0 && !other_on) assert (!in_request);
            if (other_first) assert (state == 2'd0);
            if (other_on && !other_first) assert (state != 2'd0);
            // A new reply starts on a free bus, for a request that is the oldest.
            if (tx && tx_beat == 4'd0) assert (state == 2'd0 && mine[0]);
            // Its frame matches what every other node sees.
            if (tx && tx_beat != 4'd0) assert (state == (tx_last ? 2'd2 : 2'd1));
            if (tx) assert (ctl_o != 3'b111);
            if (drive && !init) assert (!parity_bad);

            // Each accepted request is owed exactly one reply, in order.
            assert ({2'b0, live} + {4'b0, tx && tx_beat == 4'd0}
                    == {4'b0, mine[0]} + {4'b0, mine[1]} + {4'b0, mine[2]} + {4'b0, mine[3]});

            // A lock belongs to an RMW read answered for good, or to one that may still
            // be taken back. Nothing else leaves it set.
            assert (locked_ok);

            // A report ends everything at once, and nothing is sent in the quiet phase.
            if ($past(halt)) assert (!drive && depth == 2'd0 && grants == 2'd0 && live == 3'd0);
            if (quiet) assert (!drive);
            if (halted) assert (depth == 2'd0 && state == 2'd0 && grants == 2'd0);
        end

`ifdef FORMAL_COVER
        assume (init == !started);
        assume (mem_on && !expire && dis_parity && acc_start == acc_req && acc_result && acc_done);
        // Two-byte RMW reads and writes only, sent as soon as the rules allow.
        assume (grant == (grants == 2'd0));
        assume (other_request == (next_free && grants != 2'd0 && depth != 2'd3));
        assume (other_ctl[0] == (state != 2'd0));
        assume (other_macd == 16'h1120 || other_macd == 16'h3120);
        assume (other_chk == 2'b11 && rd_raw == 0 && rd_data == 0 && reg_rdata == 0);
        assume (!stop && !quiet && !timed && !married && !shadow);
        assume (!staging && !cmd_busy && !cmd_reply_valid && other_ctl != 3'b100 && !other_reply);
`endif
        cover (started && tx && depth == 2'd3 && grants != 2'd0);
        cover (started && locked && tx && ctl_o == 3'b101);
        cover (started && locked && tx && ctl_o == 3'b110 && !macd_o[1]);
        cover (started && $past(started && locked) && !locked);
        cover (started && live == 3'd2 && running);
        cover (started && tx && $past(other_on));
    end

endmodule
