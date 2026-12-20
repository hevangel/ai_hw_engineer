`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid)
            assume (!rst_n);
        else
            assume (rst_n);

        if (rst_n) begin
            if (cs_n || rd_n || !wr_n)
                assert (db_oe == 0);
            else begin
                assert (db_oe[0]);
                assert (db_oe[1] == master[13]);
            end
            if (master[13])
                assert (low_byte);
            if (master[12])
                assert (!fout);
        end

        if (past_valid && !$past(rst_n)) begin
            assert (master == 0 && low_byte && pointer == 0);
            assert (out == 0 && out_oe == 5'h1f);
        end

        if (past_valid && $past(rst_n)) begin
            if ($past(pointer_write)) begin
                assert (pointer == $past(db_i[4:0]));
                assert (low_byte);
            end else if (!$past(access_done) || $past(master[14])) begin
                assert (pointer == $past(pointer));
            end

            if ($past(data_cycle && selected_read && !c_d &&
                      !master[13] && !reading && low_byte) && selected_read && !c_d)
                assert (db_o == $past(db_o));

            if ($past(master_reset)) begin
                assert (master == 0 && low_byte == $past(low_byte));
                assert (pointer == $past(pointer));
            end
        end

        cover (past_valid && rst_n && selected_read && !c_d &&
               master[13] && db_oe == 3 && db_o == 16'hbeef);
        cover (past_valid && rst_n && !master[13] && !low_byte && pointer == 5'h09);
        cover (past_valid && rst_n && out[0] && tc[0]);
        cover (past_valid && rst_n && master[12] && !fout);
    end

    for (genvar p = 0; p < 5; p = p + 1) begin : g_properties
        localparam logic [7:0] STEP = 8'hf1 + 8'(p);
        always_ff @(posedge clk) begin
            if (past_valid && (!$past(rst_n) || $past(master_reset))) begin
                assert (mode[p] == 16'h0b00);
                assert (load_reg[p] == 0 && hold_reg[p] == 0);
            end

            if (past_valid && $past(rst_n)) begin
                if ($past(master_reset))
                    assert (count[p] == $past(count[p]));
                if ($past(command_write && command[7:5] == 3'b101 && command[p]))
                    assert (hold_reg[p] == $past(count[p]));
                if ($past(command_write && command == STEP && mode[p][4:3] == 0 &&
                          count[p] != 1))
                    assert (count[p] == $past(count[p]) - 16'd1);
            end
        end
    end
`endif
