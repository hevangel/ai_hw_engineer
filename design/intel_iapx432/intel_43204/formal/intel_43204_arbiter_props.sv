// Two arbiters on one bus with any number of others. The lines are free, but show at least
// what these two assert. Both keep one record, and never take the same grant.
module intel_43204_arbiter_props (
    input logic       clk,
    input logic       flush, load, room,
    input logic [1:0] ask, first, second,
    input logic [5:0] id_a, id_b,
    input logic       nreq_other, rq_other, more_other
);

    logic [1:0] nout, rout, won, waiting;
    logic [1:0] state_a, state_b, mode_a, mode_b;
    logic [2:0] bit_a, bit_b;
    logic [6:0] slots_a, slots_b, place_a, place_b;
    logic       nreq, rq, cont;
    assign nreq = |nout || nreq_other;
    assign rq   = |rout || rq_other;
    assign cont = &rout || (|rout && rq_other) || (rq_other && more_other);

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43204_arbiter a (.f_state_o(state_a), .f_mode_o(mode_a), .f_bit_no_o(bit_a),
        .f_slots_o(slots_a), .f_place_o(place_a), .f_waiting_o(waiting[0]), .clk(clk),
        .flush_i(flush), .new_i(ask[0]), .load_i(load), .load_first_i(first[0]),
        .load_second_i(second[0]), .won_o(won[0]), .id_i(id_a), .room_i(room), .active_i(1'b1),
        .nreqout_o(nout[0]), .rqout_o(rout[0]), .nreq_i(nreq), .rq_i(rq), .cont_i(cont),
        .rq_o(), .cont_o());
    intel_43204_arbiter b (.f_state_o(state_b), .f_mode_o(mode_b), .f_bit_no_o(bit_b),
        .f_slots_o(slots_b), .f_place_o(place_b), .f_waiting_o(waiting[1]), .clk(clk),
        .flush_i(flush), .new_i(ask[1]), .load_i(load), .load_first_i(first[1]),
        .load_second_i(second[1]), .won_o(won[1]), .id_i(id_b), .room_i(room), .active_i(1'b1),
        .nreqout_o(nout[1]), .rqout_o(rout[1]), .nreq_i(nreq), .rq_i(rq), .cont_i(cont),
        .rq_o(), .cont_o());
    /* verilator lint_on PINCONNECTEMPTY */

    logic started = 1'b0;
    always @(posedge clk) begin
        started <= 1'b1;
        if (!started) assume (flush);
        assume (id_a != id_b);
        // One request at a time. Retry follows a flush, and never meets a new request.
        if (waiting[0] || nout[0]) assume (!ask[0]);
        if (waiting[1] || nout[1]) assume (!ask[1]);
        if (load) assume (ask == 2'b00 && slots_a == 7'd0 && nout == 2'b00 && !nreq_other && !flush);
        if (slots_a > 7'd100) assume (!nreq && !(|ask));

        if (started) begin
            assert (won != 2'b11);
            assert (state_a == state_b && slots_a == slots_b && state_a != 2'd3);
            if (state_a != 2'd0) begin
                assert (bit_a == bit_b);
                assert (rout[0] == (mode_a == 2'd2) && rout[1] == (mode_b == 2'd2));
                assert (mode_a != 2'd3 && mode_b != 2'd3);
                // Only a request in the oldest slot takes part.
                if (mode_a != 2'd0) assert (waiting[0] && place_a == 7'd0);
                if (mode_b != 2'd0) assert (waiting[1] && place_b == 7'd0);
                assert (slots_a != 7'd0);
            end else assert (rout == 2'b00);
            if (waiting[0]) assert (place_a < slots_a && !nout[0]);
            if (waiting[1]) assert (place_b < slots_b && !nout[1]);
            // First come, first served.
            if (waiting == 2'b11 && place_a < place_b)
                assert (!(state_a != 2'd0 && mode_b != 2'd0));

            cover (won[0] && waiting[1] && place_b == 7'd1);
            cover (won[1] && waiting[0] && state_a == 2'd0 && place_a == 7'd0 && id_a > id_b);
            cover (state_a == 2'd2 && mode_a == 2'd1 && mode_b == 2'd2);
            cover (slots_a == 7'd3);
        end
    end

endmodule
