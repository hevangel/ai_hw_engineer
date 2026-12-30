// The sequencer keeps to the exchange of spec/chip_interface.md, section 2, whatever the 43202
// answers and wherever the microprogram counter stands:
//   - a microinstruction starts only after READY was high in a clock without a word;
//   - it has as many words as the table says, without a gap;
//   - no state waits for ever: with READY high it goes on;
//   - after a fault the operator's ID is sent and the fault microprogram starts, at once and
//     from wherever the machine was; after class 3 nothing is sent until a new instruction
//     pointer has come;
//   - before an instruction COND starts the trace microprogram, and only COND does;
//   - class 5 starts the timeout microprogram in place of an instruction.
// That each path of the microprogram consists of microinstructions, ends, and nests no more
// than 4 calls is checked by scripts/gen_microcode.py.
//
// Task cover starts from any state that task prove allows.
`ifdef COVER
`define CHECK assume
`else
`define CHECK assert
`endif
module intel_43201_sequencer_props (
    input logic         clk,
    input logic         rst_n,
    input logic         valid, undefined, fetch_fault, fetch_error, branch, absolute, fetch, message, alarm,
    input logic [8:0]   length, size, opnd,
    input logic [7:0]   operator_no,
    input logic [15:0]  target,
    input logic [5:0]   mode, sel_mode, base_kind, index_kind,
    input logic [23:0]  sel_as, base_as, index_as,
    input logic [47:0]  sel_disp, direct, base_disp, index_disp,
    input logic [6:0]   is
);
    logic        restart, ready, fetch_ready, code_end, stopped, unbuilt, f_sent;
    logic [3:0]  ip_low, f_state;
    logic [15:0] ui, f_word;
    logic [2:0]  f_depth;
    logic [1:0]  f_step;
    logic [6:0]  f_need;
    logic [11:0] f_pc;
    // The entries, from the ROM itself. Return and Return and Fault have their own trace
    // microprograms; an instruction that could not be decoded has the general one, number 0.
    logic [11:0] fault_entry, trace_entry, timeout_entry;
    intel_43201_rom rom (.operator_i(undefined || fetch_fault || fetch_error ? 8'd0 : operator_no), .addr_i(12'd0), .fault_o(fault_entry), .trace_o(trace_entry), .timeout_o(timeout_entry));
    intel_43201_sequencer dut (
        .f_state_o(f_state), .f_depth_o(f_depth), .f_sent_o(f_sent), .f_step_o(f_step), .f_need_o(f_need),
        .f_pc_o(f_pc), .f_word_o(f_word), .clk, .rst_n,
        .restart_o(restart), .ip_low_o(ip_low), .valid_i(valid), .ready_o(ready), .length_i(length),
        .undefined_i(undefined), .fetch_fault_i(fetch_fault), .fetch_error_i(fetch_error),
        .operator_i(operator_no), .size_i(size), .opnd_i(opnd), .branch_i(branch), .absolute_i(absolute),
        .target_i(target), .mode_i(mode), .sel_mode_i(sel_mode), .sel_as_i(sel_as), .sel_disp_i(sel_disp),
        .direct_i(direct), .base_kind_i(base_kind), .base_as_i(base_as), .base_disp_i(base_disp),
        .index_kind_i(index_kind), .index_as_i(index_as), .index_disp_i(index_disp), .fetch_i(fetch),
        .fetch_ready_o(fetch_ready), .code_end_o(code_end), .message_i(message), .alarm_i(alarm), .ui_o(ui),
        .is_i(is), .stopped_o(stopped), .unbuilt_o(unbuilt));

    localparam logic [3:0] Stop = 4'd0, Next = 4'd2, Head = 4'd7, Field = 4'd8, Second = 4'd10;
    localparam logic [3:0] Load = 4'd13, Note = 4'd14;

    // Extension words, from the table of microinstructions
    function automatic logic has_second(input logic [15:0] w);
        casez (w)
            16'b0000_0011_????_????, 16'b0101_????_????_????, 16'b1000_000?_????_????, 16'b1001_0???_????_????,
            16'b1010_0000_????_????, 16'b1010_0001_????_????, 16'b1111_0100_????_????, 16'b1111_0101_????_????:
                     has_second = 1'b1;
            default: has_second = 1'b0;
        endcase
    endfunction
    // Words that follow the first extension word of FORM, section 3
    function automatic logic [2:0] form_words(input logic [15:0] h);
        logic [2:0] n;
        n = h[3:2] == 2'd1 ? 3'd0 : h[3:2] == 2'd3 ? 3'd2 : 3'd1;
        if (h[1:0] != 2'd3) n = n + 3'd1;
        n = n + (h[5:4] == 2'd3 ? 3'd2 : h[5:4] == 2'd2 ? 3'd1 : 3'd0);
        n = n + (h[7:6] == 2'd3 ? 3'd2 : h[7:6] == 2'd2 ? 3'd1 : 3'd0);
        form_words = h[15] || h[14] ? 3'd0 : n;
    endfunction
    function automatic logic [2:0] ones(input logic [6:0] v);
        ones = {2'd0, v[0]} + {2'd0, v[1]} + {2'd0, v[2]} + {2'd0, v[3]} + {2'd0, v[4]} + {2'd0, v[5]} + {2'd0, v[6]};
    endfunction

`ifdef COVER
    logic       started = 1'b1;
`else
    logic       started = 1'b0;
`endif
    logic       quiet = 1'b0;              // READY was high in the clock before, and that had no word
    logic       head = 1'b0;               // the first extension word of FORM comes now
    logic [2:0] more = 3'd0;               // words that must follow
    logic       now_first;
    assign now_first = f_sent && !head && more == 3'd0;
    logic       l_live = 1'b0, l_settled = 1'b0, l_broken = 1'b0, l_idle = 1'b0, l_restart = 1'b0;
    logic [3:0] l_state = 4'd0;
    logic       l_stuck = 1'b0, l_note = 1'b0, l_begin = 1'b0, l_trace = 1'b0;
    logic [11:0] l_entry = 12'd0;
    logic        l_time = 1'b0;
    logic       settled, broken;
    assign settled = is[6] && !f_sent;
    assign broken  = is[4:0] == 5'd1 || is[4:0] == 5'd2 || is[4:0] == 5'd3;
    logic [111:0] record, l_record = 112'd0;   // the parts of the record that steer
    logic         l_valid = 1'b0, l_ready = 1'b0;
    assign record = {29'd0, size, opnd, operator_no, branch, undefined, fetch_fault, fetch_error, mode, sel_mode,
                     base_kind, index_kind, length, target, absolute, 2'd0};

    always_ff @(posedge clk) begin
        started <= 1'b1;
        quiet   <= settled;
        head    <= now_first && ui[15:8] == 8'hB0;
        if (now_first)            more <= has_second(ui) ? 3'd1 : 3'd0;
        else if (head)            more <= form_words(ui);
        else if (more != 3'd0)    more <= more - 3'd1;
        l_stuck <= is[4:0] == 5'd3;
        l_note  <= f_state == Note;
        l_begin <= f_state == Next && settled && !broken && is[4:0] != 5'd5 && !fetch && valid;
        l_time  <= f_state == Next && settled && is[4:0] == 5'd5;
        l_trace <= is[5];
        l_entry <= trace_entry;
        {l_live, l_settled, l_broken, l_restart} <= {started && rst_n, settled, broken, restart};
        {l_state, l_idle}   <= {f_state, f_state == Next && !fetch && !valid};
        {l_record, l_valid, l_ready} <= {record, valid, ready};
        if (!rst_n) {quiet, head, more} <= 5'd0;
    end

    logic [1:0] count;
    assign count = size[8:6] != 3'd0 ? 2'd3 : size[5:3] != 3'd0 ? 2'd2 : size[2:0] != 3'd0 ? 2'd1 : 2'd0;
    always_comb begin
        assume (rst_n == started);
        // The decoder holds a record until it is taken, or dropped by a restart.
        if (l_live && l_valid && !l_ready && !l_restart) assume (valid && record == l_record);

        if (started) begin
            // Words that are no microinstruction do not come out of the ROM: gen_microcode.py.
            if (f_state == 4'd9 && f_word[15:13] == 3'b100) assume (has_second(f_word));
            // Nor do those that only the decoder makes: FORM, FETCH, LEN, BREF.
            if (f_state == 4'd9) assume (f_word[15:8] != 8'hB0 && f_word[15:8] != 8'hF3 && f_word[15:9] != 7'h7A);

`ifdef COVER
            // Two parts of the ROM have every kind of word. Examples from there are quicker to find.
            assume (f_pc[11:8] == 4'd0 || f_pc[11:6] == 6'd1);
`endif

            // Exchange
            if (now_first)            `CHECK (quiet && ui != 16'h0000);
            if (head || more != 3'd0) `CHECK (f_sent);
            if (!f_sent)              `CHECK (ui == 16'h0000);
            // Where the machine stands in it
            `CHECK (f_state <= Note);
            if (f_state == Head) `CHECK (now_first && ui[15:8] == 8'hB0);
            if (f_state == Field) `CHECK (f_sent && f_need != 7'd0
                                          && (head ? form_words(ui) == ones(f_need) : more == ones(f_need) + 3'd1));
            else `CHECK (more <= 3'd1 && (!head || form_words(ui) == 3'd0));
            if (f_state == 4'd3 || f_state == 4'd5 || f_state == 4'd12 || f_state == Note) `CHECK (now_first && has_second(ui));
            else if (f_state == Second) `CHECK (now_first && has_second(ui));
            else if (now_first) `CHECK (!has_second(ui));
            if (now_first && ui[15:8] == 8'hB0) `CHECK (f_state == Head);
            if ((f_state == 4'd3 || f_state == 4'd4 || f_state == 4'd5 || f_state == 4'd6 || f_state == 4'd7 || f_state == 4'd8)) `CHECK (f_step <= count);
            if ((f_state == 4'd7 || f_state == 4'd8)) `CHECK (f_step < count);
            if ((f_state == 4'd3 || f_state == 4'd4 || f_state == 4'd5 || f_state == 4'd6 || f_state == 4'd7 || f_state == 4'd8 || f_state == 4'd12)) `CHECK (valid);

            // Every wait has an exit
            if (l_live && l_settled && !l_idle && l_state != Stop) `CHECK (f_state != l_state);
            // After a fault: LIT16 W4, the ID, the fault microprogram
            if (l_live && l_settled && l_broken && !l_stuck && l_state != Stop) `CHECK (f_state == Note && f_sent && ui == 16'h5400);
            if (l_live && l_note) `CHECK (f_state == Load && f_sent && f_pc == fault_entry && f_depth == 3'd0
                                          && ui[15:8] == 8'h00 && ui[7:0] != 8'd221 && ui[7:0] <= 8'd252);
            // A trace event comes before the instruction, even before one that cannot be decoded
            if (l_live && l_begin) `CHECK ((f_state == Load && !f_sent && f_pc == l_entry && f_depth == 3'd0) == l_trace);
            if (l_live && l_time) `CHECK (f_state == Load && !f_sent && f_pc == timeout_entry && f_depth == 3'd0);
            // Silence after class 3, until there is a new instruction pointer
            if (l_live && l_settled && l_stuck && l_state != Stop) `CHECK (f_state == Stop && !f_sent);
            if (l_live && l_state == Stop) `CHECK (!f_sent && (f_state == Stop) == !l_restart);
        end
    end

    always_ff @(posedge clk) if (started) begin
`ifdef C1
        cover (f_state == 4'd11 && l_state == 4'd12);
        cover (f_state == Stop && l_stuck && l_settled);
        cover (l_state == 4'd11 && l_restart);
`endif
`ifdef C2
        cover (head && form_words(ui) == 3'd6);
        cover (unbuilt);
`endif
`ifdef C4
        cover (l_note && ui[7:0] == 8'd222);
`endif
`ifdef C3
        cover (l_begin && l_trace);
        cover (l_state == 4'd9 && f_state == 4'd11);
        cover (l_state == 4'd2 && l_broken && l_settled);
`endif
    end
endmodule
