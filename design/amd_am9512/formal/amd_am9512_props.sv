// Formal transport proof for the Am9512 stack, status and bus interface.
// The FPU is replaced by formal/model_fpu.sv, so numerical results are free;
// this proof checks the documented stack movement and handshake behavior.
`include "documented_stack.svh"

logic formal_past = 1'b0;
logic formal_finish, busy_transfer_waiting, chsd_write;

initial assume(reset_i);

assign formal_finish = state == ST_WAIT && unit_done;
assign busy_transfer_waiting = status_q[7] && active && !cycle_done && !status_read;
assign chsd_write = unit_start && data_i[6:0] == AMD_AM9512_OP_CHSD;

always_ff @(posedge clk_i) begin
    formal_past <= 1'b1;
    if (!formal_past)
        assume(reset_i);
    assume(rd_n_i || wr_n_i);

    if (formal_past) begin
        assert(status_q[0] == 1'b0);
        assert(status_q[4] == 1'b0);
        assert(state == ST_IDLE || state == ST_WAIT);
        assert(!(state == ST_WAIT) || status_q[7]);
        assert(!(state == ST_WAIT) || status_q[6:0] == 7'd0);
        assert(!(state == ST_IDLE) || !status_q[7]);
        assert(!end_o || state == ST_IDLE);
        assert(!end_o || !status_q[7]);
        assert(data_oe_o == (!cs_n_i && !rd_n_i));
        assert(pause_n_o == !(!cs_n_i && ((rd_n_i && wr_n_i) ||
                                          (active && !cycle_done))));
        if (busy_transfer_waiting)
            assert(!pause_n_o);

        if ($past(reset_i)) begin
            assert(state == ST_IDLE);
            assert(stack_q == {128{1'b0}});
            assert(status_q == 8'h00);
            assert(!cycle_done);
            assert(!end_pending);
            assert(!service_pending);
            assert(!err_q);
        end else if ($past(formal_finish)) begin
            assert(state == ST_IDLE);
            assert(end_o);
            assert(stack_q == documented_stack($past(command_q[6:0]),
                                               $past(stack_q),
                                               $past(s_result), $past(d_result)));
            assert(status_q == documented_status($past(command_q[6:0]),
                                                 $past(stack_q),
                                                 $past(s_status), $past(d_status)));
            assert(service_pending == ($past(command_q[7]) && $past(svack_n_i)));
        end else begin
            if ($past(state == ST_WAIT)) begin
                assert(stack_q == $past(stack_q));
                if ($past(busy_transfer_waiting))
                    assert(!cycle_done);
                if ($past(status_read && !cycle_done)) begin
                    assert(cycle_done);
                    assert(read_latch == $past(status_q));
                    assert(!err_o);
                end
            end
            if ($past(chsd_write)) begin
                assert(stack_q == documented_stack(AMD_AM9512_OP_CHSD, $past(stack_q),
                                                   32'd0, 64'd0));
                assert(status_q == documented_status(AMD_AM9512_OP_CHSD, $past(stack_q),
                                                     5'd0, 5'd0));
            end
        end

        cover(state == ST_WAIT);
        cover(formal_finish && command_q[6:0] == AMD_AM9512_OP_SADD);
        cover(formal_finish && command_q[6:0] == AMD_AM9512_OP_DDIV);
        cover(!status_q[7] && status_q[3]);
        cover(!status_q[7] && status_q[2]);
        cover(!status_q[7] && status_q[1]);
        cover(svreq_o);
        cover(end_o);
        cover(reset_i && state == ST_WAIT);
        cover(busy_transfer_waiting && !rd_n_i);
        cover(busy_transfer_waiting && !wr_n_i && !cd_i);
        cover(busy_transfer_waiting && !wr_n_i && cd_i);
        cover(state == ST_WAIT && status_read && !cycle_done && !unit_done);
        cover(chsd_write && stack_q[127:116] == 12'h800 && stack_q[115:64] != 52'd0);
    end
end
