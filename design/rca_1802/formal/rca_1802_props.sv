// Formal properties included inside rca_1802 under `ifdef FORMAL

logic f_past_valid = 1'b0;
always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!f_past_valid) begin
        assume(!rst_n);
    end else begin
        assume(rst_n);
    end
end

always_ff @(posedge clk) begin
    if (f_past_valid && $past(!rst_n)) begin
        assert(x_reg    == 4'h0);
        assert(p_reg    == 4'h0);
        assert(q_reg    == 1'b0);
        assert(ie_reg   == 1'b1);
        assert(r[0]     == 16'h0000);
        assert(idle_reg == 1'b0);
        assert(state    == ST_FETCH);
    end

    // Mutual exclusivity of read/write strobes
    assert(!(mrd_n_o == 1'b0 && mwr_n_o == 1'b0));

    // Soft RESET invariant
    if (f_past_valid && $past(rst_n && mode_reset)) begin
        assert(x_reg    == 4'h0);
        assert(p_reg    == 4'h0);
        assert(q_reg    == 1'b0);
        assert(ie_reg   == 1'b1);
        assert(r[0]     == 16'h0000);
        assert(idle_reg == 1'b0);
        assert(state    == ST_FETCH);
    end

    // PAUSE freezes architectural pointers and Q
    if (f_past_valid && $past(rst_n && mode_pause)) begin
        assert(state == $past(state));
        assert(p_reg == $past(p_reg));
        assert(x_reg == $past(x_reg));
        assert(q_reg == $past(q_reg));
        assert(d_reg == $past(d_reg));
    end

    // SEQ / REQ semantics in RUN mode
    if (f_past_valid && $past(rst_n && mode_run && state == ST_EXEC && ir_reg == 8'h7B)) begin
        assert(q_reg == 1'b1);
    end
    if (f_past_valid && $past(rst_n && mode_run && state == ST_EXEC && ir_reg == 8'h7A)) begin
        assert(q_reg == 1'b0);
    end

    // Interrupt entry saves {X,P} in T, sets P=1, X=2, IE=0
    if (f_past_valid && $past(rst_n && mode_run && state == ST_INT)) begin
        assert(t_reg  == {$past(x_reg), $past(p_reg)});
        assert(p_reg  == 4'h1);
        assert(x_reg  == 4'h2);
        assert(ie_reg == 1'b0);
        assert(state  == ST_FETCH);
    end

    // Reachability covers
    if (rst_n) begin
        cover(q_reg == 1'b1);
        cover(state == ST_INT);
        cover(state == ST_DMA);
        cover(idle_reg == 1'b1);
        cover(p_reg == 4'h3 && x_reg == 4'h2);
    end
end
