// The bus master of the 43202 and the bus monitor of the 43201 on one bus, with any
// requests and any slave. The bus state is followed here from the pins alone, by the rules
// of 171873-001 Figure 11 and Tables 1 to 4.
//
// Task prove shows the control part, task data what is transferred: one chosen byte of
// every access. Task data may assume the control part, which does not depend on it.
`ifdef DATA
`define CONTROL assume
`else
`define CONTROL assert
`endif
module intel_43202_bus_props (
    input logic        clk,
    input logic        rst_n,
    input logic        clear,
    input logic        valid,
    input logic        other,
    input logic        write,
    input logic        rmw,
    input logic [2:0]  length,
    input logic [1:0]  modifier,
    input logic [23:0] addr,
    input logic [79:0] data,
    input logic        cancel,
    input logic [15:0] slave_acd,
    input logic        ics,
    input logic        taken
);
    logic        ready, rsp, rsp_error, rsp_cancelled, locked, oe, prq, bout;
    logic [79:0] rdata;
    logic [15:0] cpu_acd, acd;
    logic        ins, ins_error, message;
    logic [31:0] ins_data;
    logic [2:0]  ins_bytes;
    logic [2:0]  f_state, f_left, f_mon;
    logic [3:0]  f_mon_left;
    logic        f_over, f_level, f_high;
    logic [2:0]  f_word, f_quiet;
    logic [7:0]  f_spec, f_mon_spec;
    logic [23:0] f_addr;
    assign acd = oe ? cpu_acd : slave_acd;

    intel_43202_bus dut (
        .f_state_o(f_state), .f_left_o(f_left), .f_over_o(f_over), .f_word_o(f_word), .f_spec_o(f_spec), .f_addr_o(f_addr),
        .clk, .rst_n, .clear_i(clear), .req_valid_i(valid), .req_ready_o(ready),
        .req_other_i(other), .req_write_i(write), .req_rmw_i(rmw), .req_length_i(length),
        .req_modifier_i(modifier), .req_addr_i(addr), .req_data_i(data), .cancel_i(cancel),
        .rsp_valid_o(rsp), .rsp_error_o(rsp_error), .rsp_cancelled_o(rsp_cancelled),
        .rsp_data_o(rdata), .locked_o(locked), .acd_i(acd), .acd_o(cpu_acd), .acd_oe_o(oe),
        .prq_o(prq), .ics_i(ics), .bout_mid_o(bout));
    intel_43201_monitor mon (
        .f_state_o(f_mon), .f_left_o(f_mon_left), .f_level_o(f_level), .f_quiet_o(f_quiet), .f_high_o(f_high), .f_spec_o(f_mon_spec),
        .clk, .rst_n, .clear_i(clear), .acd_i(acd), .prq_i(prq), .ics_i(ics),
        .ins_valid_o(ins), .ins_data_o(ins_data), .ins_bytes_o(ins_bytes),
        .ins_error_o(ins_error), .message_o(message), .taken_i(taken));

    logic started = 1'b0;
    always_ff @(posedge clk) started <= 1'b1;
    always_comb begin
        if (!started) assume (!rst_n);
        assume (length <= 3'd5);
    end

    // ------------------------------------------- the bus, as a slave sees it
    localparam logic [2:0] Idle = 3'd0, Second = 3'd1, Data = 3'd2, End = 3'd3;
    logic [2:0]  s;
    logic [7:0]  spec;
    logic [3:0]  left;                     // transfers after this one
    logic        s_first;
    assign s_first = prq && (s == Idle || s == End);
    always_ff @(posedge clk) begin
        case (s)
            Second: s <= prq ? Idle : Data;
            Data: if (ics) begin
                left <= left - 4'd1;
                if (left == 4'd0) s <= End;
            end
            default: s <= Idle;
        endcase
        if (s_first) begin
            s    <= Second;
            spec <= acd[15:8];
            left <= acd[12:10] == 3'd0 ? 4'd0 : {1'b0, acd[12:10]} - 4'd1;
        end
        if (!rst_n || clear) s <= Idle;
    end

    // ------------------------------------------------- the accepted requests
    // At most two at once: one in its last state, one in its first.
    logic        r_other, r_write, r_rmw;
    logic [2:0]  r_length;
    logic [1:0]  r_modifier;
    logic [23:0] r_addr;
    logic [1:0]  open;                     // accepted, without a response
    logic        lock, last_error;
    logic        accept;
    assign accept = valid && ready;
    always_ff @(posedge clk) begin
        if (accept) begin
            r_other <= other; r_write <= write; r_rmw <= rmw;
            r_length <= length; r_modifier <= modifier; r_addr <= addr;
        end
        open <= open + {1'b0, accept} - {1'b0, rsp};
        if (rsp && s == End && spec[5] && !spec[6] && !ics) lock <= 1'b1;
        if (s == Data && ics && left == 4'd0 && spec[5] && spec[6]) lock <= 1'b0;
        last_error <= rsp && rsp_error;
        if (!rst_n || clear) begin
            open       <= 2'd0;
            lock       <= 1'b0;
            last_error <= 1'b0;
        end
    end

    // ------------------------------------------------------------ properties
    always_comb if (started && rst_n) begin
        // The two blocks agree with the pins about the state.
        `CONTROL (f_state <= 3'd5);
        `CONTROL ((s == Second) == (f_state == 3'd2 || f_state == 3'd3));
        `CONTROL ((s == Data) == (f_state == 3'd4));
        `CONTROL ((s == End) == (f_state == 3'd5 || (f_state == 3'd1 && f_over)));
        `CONTROL (!f_over || f_state == 3'd1);
        `CONTROL (s <= End && (s == Second) == (f_mon == 3'd1) && (s == Data) == (f_mon == 3'd3)
                  && (s == End) == (f_mon == 3'd4) && f_mon <= 3'd4);
        if (s == Second || s == Data) `CONTROL (left <= 4'd4 && left == {1'b0, f_left} && left == f_mon_left);

        if (s != Idle || prq) `CONTROL (f_spec == {r_other, r_write, r_rmw, r_length, r_modifier}
                                        && f_addr == r_addr && r_length <= 3'd5);
        if (s != Idle) `CONTROL (f_mon_spec == spec && spec[4:2] <= 3'd5);

        // PRQ is high only in the first state, and in the second of a cancelled access.
        `CONTROL (prq == (f_state == 3'd1 || f_state == 3'd3));
        // Nobody else may drive ACD while the processor does, and the other way round.
        if (s == Data) `CONTROL (oe == spec[6]);
        if (s == Idle || s == End) `CONTROL (oe == prq);
        if (s == Second) `CONTROL (oe);
        if (oe) `CONTROL (bout);
        if (s == Data && !spec[6]) `CONTROL (!bout);
        if (s == End && prq) `CONTROL (spec[6]);

        if (s == Second || s == Data)
            `CONTROL (left <= (spec[4:2] == 3'd0 ? 4'd0 : {1'b0, spec[4:2]} - 4'd1));

        // The access on the bus is the one that was accepted.
        if (s_first)
            `CONTROL (acd == {r_other, r_write, r_rmw, r_length, r_modifier, r_addr[7:0]});
        if (s == Second && !prq) `CONTROL (acd == r_addr[23:8]);
        if (s == Second || s == Data) `CONTROL (spec == {r_other, r_write, r_rmw, r_length, r_modifier});

        // Every accepted request ends once, in the right state.
        `CONTROL (rsp == ((s == End) || (s == Second && prq)));
        `CONTROL (!rsp || open != 2'd0);
        `CONTROL (open == {1'b0, s != Idle || prq} + {1'b0, s == End && prq});
        if (rsp) `CONTROL (rsp_cancelled == (s == Second));
        if (rsp_cancelled) `CONTROL (!rsp_error);
        if (clear) `CONTROL (!ready);
        if (rsp && s == End) `CONTROL (rsp_error == ics);

        // Between the halves of a read-modify-write there is only its write.
        `CONTROL (locked == lock);
        if (lock && accept && s == Idle) `CONTROL (rmw && write);
        if (lock && s != Idle) `CONTROL (r_rmw && r_write || (s == End && !prq));
        if (lock && s == Idle && prq) `CONTROL (r_rmw && r_write);
        if (r_rmw && r_write && s == Second) `CONTROL (!prq);

        // An access that overlapped a bus error does not take place.
        if (s == Second && last_error) `CONTROL (prq || (r_rmw && r_write));

        // Instruction data: announced exactly with the response of such a read
        `CONTROL (ins == (s == End && !spec[7] && !spec[6] && spec[1:0] == 2'b00));
    end

    // An access goes on in every clock in which the slave does not stretch.
    always_ff @(posedge clk) if (started && $past(started) && $past(rst_n) && !$past(clear)) begin
        if ($past(s) == Data && $past(ics)) `CONTROL (s == End || left == $past(left) - 4'd1);
        if ($past(s) == Data && !$past(ics)) `CONTROL (s == Data && oe == $past(oe) && (!oe || cpu_acd == $past(cpu_acd)));
        // BOUT rises in the middle of Ti exactly if an access follows.
        if ($past(s) == Idle && !$past(prq)) `CONTROL (prq == $past(bout));
        if ($past(s) == Idle && $past(valid) && !lock && !$past(prq)) `CONTROL (prq);
    end

    // -------------------------------------------------------------- messages
    // ICS speaks of messages in Ti, T1 and T2, but not right after a cancelled T2 and not
    // within five clocks of CLR/. A fall in this sequence is a message.
    logic       level, noticed, skip;
    logic [2:0] quiet;
    always_ff @(posedge clk) begin
        skip <= s == Second && prq;
        if (quiet != 3'd0) quiet <= quiet - 3'd1;
        if (taken) noticed <= 1'b0;
        if ((s == Second || (s == Idle && !skip)) && quiet == 3'd0) begin
            level <= ics;
            if (level && !ics) noticed <= 1'b1;
        end
        if (!rst_n || clear) begin
            level <= 1'b1; noticed <= 1'b0; skip <= 1'b0;
            quiet <= rst_n ? 3'd5 : 3'd0;
        end
    end
    always_comb if (started && rst_n) begin
        `CONTROL (message == noticed);
        `CONTROL (skip == (f_mon == 3'd2));
        `CONTROL (f_level == level && f_quiet == quiet);
    end

`ifdef DATA
    // One byte of each access
    (* anyconst *) logic [3:0] byte_no;
    logic [7:0] w_byte, r_byte;
    logic       have;                      // the slave has sent it
    logic       in_range;
    logic [3:0] word;                      // transfer that goes on now
    assign word     = (spec[4:2] == 3'd0 ? 4'd0 : {1'b0, spec[4:2]} - 4'd1) - left;
    assign in_range = spec[4:2] == 3'd0 ? byte_no == 4'd0 : byte_no < {spec[4:2], 1'b0};
    always_comb assume (byte_no < 4'd10);
    always_ff @(posedge clk) begin
        if (accept) w_byte <= data[{byte_no, 3'd0} +: 8];
        if (s_first) have <= 1'b0;
        if (s == Data && ics && word == {1'b0, byte_no[3:1]}) begin
            r_byte <= byte_no[0] ? acd[15:8] : acd[7:0];
            have   <= 1'b1;
        end
    end
    always_comb if (started && rst_n) begin
        if (s == Second || s == Data) assert (f_word == (s == Second ? 3'd0 : word[2:0]));
        if (s_first) assert (f_word == 3'd0);
        if ((s_first ? r_write : (s == Second || s == Data) && spec[6]))
            assert (rdata[{byte_no, 3'd0} +: 8] == w_byte);
        if ((s == Second || s == Data) && in_range) begin
            if (s == Second) assert (!have);
            if (s == Data) assert (have == (word > {1'b0, byte_no[3:1]}));
        end
        // Written: the byte is on ACD in its transfer.
        if (s == Data && spec[6] && in_range && word == {1'b0, byte_no[3:1]})
            assert ((byte_no[0] ? acd[15:8] : acd[7:0]) == w_byte);
        // Read: the response has the byte.
        if ((s == Data || (s == End && !prq)) && !spec[6] && in_range && have)
            assert (rdata[{byte_no, 3'd0} +: 8] == r_byte);
        if (s == End && !spec[6] && in_range) assert (have);
        // So has the instruction data. Its reads have at most 4 bytes.
        if (s == Second) assert (!f_high);
        if (s == Data) assert (f_high == (word != 4'd0));
        if ((s == Data || s == End) && !spec[6] && in_range && have && spec[4:2] <= 3'd2)
            assert (ins_data[{byte_no[1:0], 3'd0} +: 8] == r_byte);
        // A read of one byte does not pass on what floats on the other half.
        if (s == End && !spec[6] && spec[4:2] == 3'd0) assert (rdata[15:8] == 8'h00 && ins_data[31:8] == 24'd0);
    end
`else
    always_comb if (started && rst_n && !clear) begin
        cover (rsp && spec == 8'b0101_0111 && s == End && !ics);        // 10 bytes written
        cover (rsp && spec == 8'b0001_0111 && s == End && !ics);        // and read
        cover (s == End && prq && ics);                                 // overlapped, with an error
        cover (s == Second && prq && !last_error);
        cover (s == Second && prq && last_error);
        cover (lock && s == Second);
        cover (lock && valid && !ready && s == Idle);
        cover (message && s == End);
        cover (ins && ins_error);
        cover (ins && !ins_error && ins_bytes == 3'd4);
        cover (s == Data && !ics && left == 4'd2);
    end
`endif
endmodule
