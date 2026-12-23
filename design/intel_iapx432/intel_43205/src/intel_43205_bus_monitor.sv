// Memory bus monitor: message framing, grants, reply order, timeout and parity.
// Every node on a memory bus keeps the same record; nothing here is specific to
// the MCU. Sources: 172487-001 pp.5-13, 5-17, C-17, F-2 to F-8; 210963-001 pp.12,
// 13, 17; US 4,480,307 for grants, pipeline and the rule for sending a reply.
module intel_43205_bus_monitor (
`ifdef FORMAL
    output logic [3:0]  f_mine_o,          // oldest request in bit 0
    output logic [1:0]  f_state_o,
    output logic [1:0]  f_grants_o,
    output logic [1:0]  f_depth_o,
    output logic        f_expire_o,
    output logic        f_next_free_o,
    output logic        f_index_ok_o,
    output logic [7:0]  f_margin_o,        // clocks to the next timeout, 255 or more
    output logic [3:0]  f_beat_o,
    output logic        f_in_request_o,
    output logic        f_in_reply_o,
`endif
    input  logic        clk,
    input  logic        init_i,

    // Recovery (pp.8-3, 8-5). The record is dropped while quiet_i is 1. While timed_i
    // is 1 the decrementer measures a recovery interval instead of the timeout.
    input  logic        quiet_i,
    input  logic        timed_i,
    output logic        timer_end_o,       // last clock of the interval

    // The bus, including what this node drives. An idle bus is all ones.
    input  logic [15:0] macd_i,
    input  logic [2:0]  ctl_i,
    input  logic [1:0]  chk_i,
    input  logic        rq_i,              // active high here
    input  logic        cont_i,
    output logic        parity_bad_o,      // in this clock

    // Request being received
    output logic        req_beat_o,        // this clock belongs to a request
    output logic [3:0]  beat_o,            // its position in the message, up to 15
    output logic        req_last_o,        // its last clock
    input  logic        accept_i,          // with req_last_o: this node will reply

    // Replies
    output logic        may_reply_o,       // a reply may start in the next clock
    output logic        reply_first_o,     // first clock of any reply
    output logic        reply_mine_o,      // it answers a request that this node accepted
    output logic        reply_last_o,      // last clock of any reply
    output logic        timeout_mine_o,    // the oldest request of this node timed out
    input  logic [7:0]  timeout_duration_i,
    output logic [7:0]  timeout_msb_o,

    // For a BIU, which also sends requests
    output logic        may_request_o,     // the grant at the head may be used in the next clock
    output logic        used_o,            // a request or notification uses up a grant
    output logic        req_first_o,
    output logic        note_first_o,
    output logic        pop_o,             // the oldest request has its reply, or timed out
    output logic        expire_o,
    output logic        in_reply_o,        // this clock belongs to a reply
    output logic [1:0]  grants_o,
    output logic [1:0]  depth_o
);

    // Framing. A code with bit 0 clear means that one clock remains.
    localparam logic [1:0] StFree = 2'd0;
    localparam logic [1:0] StBody = 2'd1;
    localparam logic [1:0] StLast = 2'd2;
    logic [1:0] state;
    logic       in_request, in_reply;
    logic [3:0] beat;

    logic idle_code, first, req_first, reply_first, note_first;
    assign idle_code   = ctl_i == 3'b111 || ctl_i == 3'b101;
    assign first       = state == StFree && !idle_code;
    assign req_first   = first && ctl_i[2:1] == 2'b00;
    assign reply_first = first && (ctl_i[2:1] == 2'b01 || ctl_i == 3'b110);
    assign note_first  = first && ctl_i == 3'b100;

    assign beat_o     = (state == StFree) ? 4'd0 : beat;
    assign req_beat_o = req_first || (state != StFree && in_request);
    assign req_last_o = state == StLast && in_request;
    assign reply_first_o = reply_first;
    assign reply_mine_o  = depth != 2'd0 && mine[head];
    assign reply_last_o  = state == StLast && in_reply;

    always_ff @(posedge clk) begin
        if (init_i || quiet_i) begin
            state <= StFree;
        end else begin
            unique case (state)
                StFree:  if (first) state <= ctl_i[0] ? StBody : StLast;
                StBody:  if (idle_code) state <= StFree;       // broken off
                         else if (!ctl_i[0]) state <= StLast;
                default: state <= StFree;
            endcase
        end
        if (state == StFree) begin
            in_request <= req_first;
            in_reply   <= reply_first;
            beat       <= 4'd1;
        end else if (beat != 4'd15) begin
            beat <= beat + 4'd1;
        end
    end

    // One request alone (RQ and no CONT) is a grant. A request or notification
    // uses one up.
    logic [1:0] grants;
    logic       grant, used;
    assign grant = rq_i && !cont_i;
    assign used  = (req_first || note_first) && grants != 2'd0;
    always_ff @(posedge clk) begin
        if (init_i || quiet_i) grants <= 2'd0;
        else if (grant && !used && grants != 2'd3) grants <= grants + 2'd1;
        else if (used && !grant) grants <= grants - 2'd1;
    end

    // Requests waiting for a reply, oldest at head. mine marks those for this node.
    logic [3:0] mine;
    logic [1:0] head, tail;
    logic [1:0] depth;                     // at most three (p.F-2)
    logic       push, pop, expire;
    assign push = req_first && depth != 2'd3;
    assign pop  = depth != 2'd0 && (reply_first || expire);
    always_ff @(posedge clk) begin
        if (init_i || quiet_i) begin
            head  <= 2'd0;
            tail  <= 2'd0;
            depth <= 2'd0;
            mine  <= '0;
        end else begin
            if (push) begin
                mine[tail] <= 1'b0;
                tail       <= tail + 2'd1;
            end
            if (req_last_o) mine[tail - 2'd1] <= accept_i;
            if (pop) head <= head + 2'd1;
            depth <= depth + {1'b0, push} - {1'b0, pop};
        end
    end

    // Timeout: it stands in for the missing reply in every node (p.5-17).
    // ASSUMPTION: K36. The decrementer starts again for each request that becomes
    // the oldest one. Requests do not time out in the permanent error window: the
    // decrementer is in use then (US 4,438,494).
    logic [23:0] timer;
    assign expire         = depth != 2'd0 && timer == 24'd1 && !reply_first && !timed_i;
    assign timer_end_o    = timed_i && timer == 24'd1;
    assign timeout_mine_o = expire && mine[head];
    assign timeout_msb_o  = timer[23:16];
    always_ff @(posedge clk) begin
        if (init_i || (timed_i ? timer_end_o : (depth == 2'd0 || pop))) timer <= {timeout_duration_i, 16'd128};
        else timer <= timer - 24'd1;
    end

    // A reply goes out when no grant is waiting or the pipeline is full.
    logic next_free;
    assign next_free   = state == StLast || (state == StFree && idle_code);
    assign may_reply_o = next_free && depth != 2'd0 && mine[head] && !expire
                       && (grants == 2'd0 || depth == 2'd3);

    assign may_request_o = next_free && grants != 2'd0 && depth != 2'd3;
    assign used_o        = used;
    assign req_first_o   = req_first;
    assign note_first_o  = note_first;
    assign pop_o         = pop;
    assign expire_o      = expire;
    assign in_reply_o    = reply_first || (state != StFree && in_reply);
    assign grants_o      = grants;
    assign depth_o       = depth;

    // CHK1: even over the odd-numbered lines; CHK0: odd over the others.
    assign parity_bad_o =
        (^{macd_i[15], macd_i[13], macd_i[11], macd_i[9], macd_i[7], macd_i[5], macd_i[3],
           macd_i[1], ctl_i[1], chk_i[1]})
     || !(^{macd_i[14], macd_i[12], macd_i[10], macd_i[8], macd_i[6], macd_i[4], macd_i[2],
            macd_i[0], ctl_i[2], ctl_i[0], chk_i[0]});

`ifdef FORMAL
    assign f_beat_o       = beat;
    assign f_in_request_o = in_request;
    assign f_in_reply_o   = in_reply;
    assign f_state_o     = state;
    assign f_grants_o    = grants;
    assign f_depth_o     = depth;
    assign f_expire_o    = expire;
    assign f_next_free_o = next_free;
    // A request being received is the newest in the record, not yet marked, and too
    // young to time out.
    assign f_index_ok_o  = (tail - head) == depth && state <= StLast && timer != 24'd0
                         && (state == StFree || (beat != 4'd0 && !(in_reply && in_request)))
                         && (state == StFree || !in_request
                             || (depth != 2'd0 && !mine[tail - 2'd1]
                                 && (depth != 2'd1 || timed_i || timer + {20'b0, beat} >= 24'd128)));
    assign f_margin_o    = (timed_i || timer > 24'd255) ? 8'd255 : timer[7:0];
    always_comb begin
        for (int i = 0; i < 4; i++)
            f_mine_o[i] = (2'(i) < depth) && mine[2'(head + 2'(i))];
    end
`endif

endmodule
