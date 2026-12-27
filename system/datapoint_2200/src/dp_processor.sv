// Datapoint 2200 Version I processor board (drawing 03-1-01-0019, sheets 1-6).
//
// A bit-serial machine built around the recirculating main memory. Memory
// delivers one word per 8.13 us; the processor stops the memory clocks while an
// instruction does not need them, so the next sequential word is always about
// to appear, and any other address waits for the registers to come round.
//
// Word sequence (all transitions fall in the two gap steps, 8 and 9):
//   FETCH      the word at P shifts into the instruction register;
//   indirect   HL replaces P, wait for that word, transfer it;
//   EXECUTE    one word: register transfer, immediate byte, interface strobe;
//   JUMP 2     second address byte of a taken jump or call.
module dp_processor (
    input  logic        clk,
    input  logic        rst_n,
    // scheduler
    input  logic        div64,
    input  logic        phi_reg,
    input  logic        en_comp,
    input  logic        strobe1,
    input  logic        strobe2,
    input  logic        strobe4,
    input  logic        late,
    // console and restart loader
    input  logic        run_sw,        // starts on the trailing edge
    input  logic        stop,          // HALT line held low
    input  logic        reset_p,
    input  logic        inc_p,
    input  logic        eor_reboot,    // end of the restart record: clear P, then run
    input  logic        ext_write,     // MEMORY WRITE READY
    input  logic        ext_data,      // restart data on the memory output bus
    // main memory
    input  logic        mem_data,
    output logic        bus_data,      // MEM INPUTS
    output logic [12:0] address,
    output logic        mem_read,
    output logic        mem_write,
    output logic        mem_clocks,    // complement of INH MEMORY
    output logic [5:0]  mem_word,      // position counter: word now at the outputs
    output logic        word_select,
    // interface
    input  logic [7:0]  a_in,
    output logic [7:0]  a_out,
    output logic        ex_strobe,     // external command during an execution word
    output logic        input_strobe,
    output logic [4:0]  ex_code,       // instruction bits 5-1
    // observation
    output logic        halt_line,     // HALT line low: also stops the tape
    output logic        running,
    output logic        fetching,
    output logic        executing,     // any execution or indirect word
    output logic        instruction_end,
    output logic [7:0]  ir,
    output logic [7:0]  reg_b,
    output logic [7:0]  reg_c,
    output logic [7:0]  reg_d,
    output logic [7:0]  reg_e,
    output logic [7:0]  reg_h,
    output logic [7:0]  reg_l,
    output logic [3:0]  flags,         // {parity, sign, zero, carry}
    output logic [3:0]  sp
);
    // ---- sequencing state -------------------------------------------------
    logic next_is_fetch;   // Z71A
    logic execute;         // Z32B
    logic hl_out;          // Z70A: the address counter holds HL
    logic take;            // Z31B: taken jump or call in progress
    logic jump2;           // Z52A: second address byte
    logic run_line_q;      // for the trailing edge of RUN SW / EOR REBOOT

    logic acquire, mem_indirect, mem_rw, decode_enable, need_hl;
    logic mem_start, mem_stop, jump_done, next_opcode, next_is_fetch_d;

    logic halt, load_imm, imm_byte, alu, load_reg, shift, shift_right, call_jump, io, io_input;
    logic ret, one_word, reg_op, do_jump_call, do_call, do_return, flag;
    logic [7:0] rd, wr;
    logic reg_bus, a_rd;
    logic carry, zero, sign, parity;

    assign acquire       = fetching && div64 && late;
    assign mem_indirect  = hl_out && word_select;
    assign mem_rw        = execute || mem_indirect;
    assign decode_enable = mem_rw || acquire;
    assign executing     = mem_rw;
    assign halt_line     = stop || halt;

    dp_decode u_decode (
        .ir, .enable(decode_enable), .flag,
        .halt, .load_imm, .imm_byte, .alu, .load_reg, .shift, .shift_right, .call_jump,
        .io, .io_input, .ret, .one_word, .reg_op, .rd, .wr, .do_jump_call, .do_call, .do_return
    );

    assign need_hl         = acquire && one_word && (rd[7] || wr[7]);
    assign mem_stop        = strobe1 && acquire && ((one_word && !(rd[7] || wr[7])) || ret);
    assign mem_start       = strobe4 && mem_rw && !take;
    assign jump_done       = strobe2 && jump2;
    assign next_opcode     = mem_start || jump_done;
    assign next_is_fetch_d = next_opcode ? running : next_is_fetch;
    assign instruction_end = next_opcode;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            running       <= 1'b0;
            next_is_fetch <= 1'b0;
            fetching      <= 1'b0;
            execute       <= 1'b0;
            hl_out        <= 1'b0;
            take          <= 1'b0;
            jump2         <= 1'b0;
            word_select   <= 1'b0;
            mem_clocks    <= 1'b1;
            mem_word      <= 6'd0;
            run_line_q    <= 1'b0;
        end else begin
            run_line_q    <= run_sw || eor_reboot;
            next_is_fetch <= next_is_fetch_d;

            if (stop || halt) running <= 1'b0;
            else if (run_line_q && !(run_sw || eor_reboot)) begin
                if (!running) next_is_fetch <= 1'b1;   // KICK START, Z71B
                running <= 1'b1;
            end

            // The position counter steps at the start of the gap after a word.
            if (phi_reg && div64 && mem_clocks) mem_word <= mem_word + 6'd1;

            if (mem_start)     mem_clocks <= 1'b1;
            else if (mem_stop) mem_clocks <= 1'b0;

            if (strobe1 && acquire) take <= do_jump_call;
            else if (jump_done)     take <= 1'b0;

            if (strobe4 && need_hl) hl_out <= 1'b1;
            else if (mem_start)     hl_out <= 1'b0;

            // STROBE 4 is the last phase of the word, so the word boundary
            // falls on the same clock edge.
            if (strobe4) begin
                word_select <= 1'b0;
                fetching    <= 1'b0;
                jump2       <= execute && take;
                if (fetching)                                        execute <= !need_hl;
                else if (execute && (next_is_fetch_d || !running))   execute <= 1'b0;
            end
            if (en_comp && (mem_word == address[5:0])) begin
                word_select <= 1'b1;
                if (next_is_fetch) begin
                    fetching      <= 1'b1;
                    next_is_fetch <= 1'b0;
                end
            end
        end
    end

    // ---- instruction register, Z26 -----------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) ir <= 8'd0;
        else if (phi_reg && fetching) ir <= {bus_data, ir[7:1]};
    end

    // ---- operand bus: open-collector MEM OUTPUTS ---------------------------
    assign a_rd     = rd[0] || shift;
    assign mem_read = fetching || (mem_rw && imm_byte) || rd[7] || (take && (execute || jump2));
    assign mem_write = ext_write || wr[7];
    assign bus_data = (mem_read && mem_data) || reg_bus || (a_rd && a_out[0]) || ext_data;

    // ---- registers and arithmetic ------------------------------------------
    dp_registers u_registers (
        .clk, .rst_n, .bit_clk(phi_reg && mem_rw && reg_op), .data(bus_data), .rd, .wr,
        .bus(reg_bus), .b(reg_b), .c(reg_c), .d(reg_d), .e(reg_e), .h(reg_h), .l(reg_l)
    );

    logic input_q, input_word;
    assign input_word   = mem_rw && io_input;
    assign input_strobe = input_word && !late;
    always_ff @(posedge clk) input_q <= rst_n && input_strobe;

    dp_alu u_alu (
        .clk, .rst_n, .data(bus_data), .bit_clk(phi_reg), .div64, .acquire, .execute(mem_rw),
        .strobe2, .strobe4, .parallel_load(input_q && !input_strobe), .parallel_in(a_in),
        .op(ir[5:3]), .alu, .shift, .shift_right, .load(load_reg || load_imm),
        .a_select(rd[0] || wr[0]), .a(a_out), .carry, .zero, .sign, .parity
    );
    assign flags = {parity, sign, zero, carry};
    assign flag  = flags[ir[4:3]];

    // ---- address counter and stack -----------------------------------------
    logic need_hl_q;       // need_hl rises at step 8 T2; that edge counts P once
    always_ff @(posedge clk) need_hl_q <= rst_n && need_hl;

    dp_address u_address (
        .clk, .rst_n,
        .clear(reset_p || eor_reboot),
        .count(inc_p
               || (need_hl && !need_hl_q)
               || (strobe2 && (mem_rw || (acquire && (imm_byte || (call_jump && !take)))))
               || (strobe4 && (do_return || (acquire && call_jump)))),
        .load_stack(strobe2 && (mem_indirect || (acquire && do_return))),
        .load_temp(jump_done),
        .load_hl(strobe4 && need_hl),
        .hl({reg_h[4:0], reg_l}),
        .stack_write((strobe2 && need_hl) || (strobe1 && do_call)),
        .stack_up(strobe2 && acquire && do_call),
        .stack_down(strobe1 && acquire && do_return),
        .temp_clk(phi_reg && take && (execute || jump2)),
        .data(bus_data), .address, .sp
    );

    // ---- interface strobes -------------------------------------------------
    assign ex_strobe = mem_rw && io && !io_input;
    assign ex_code   = ir[5:1];
`ifdef FORMAL
    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) if (!past) assume (!rst_n);
    // Strobe order, proved in dp_scheduler.
    logic tail, decoded, memory_op;
    always_ff @(posedge clk) begin
        tail    <= rst_n && !strobe4 && (tail || strobe2);
        decoded <= rst_n && !strobe4 && (decoded || strobe1);
    end
    always_comb begin
        assume (!(en_comp && tail) && !(phi_reg && decoded) && (!strobe4 || (div64 && late && decoded && tail)));
        memory_op = (ir[7:6] == 2'd2 && ir[2:0] == 3'd7) || (ir[7:6] == 2'd3 && (ir[5:3] == 3'd7 || ir[2:0] == 3'd7));
    end
    // RUN is a key: nobody releases it within 8 us of pressing STOP.
    always_ff @(posedge clk)
        if (fetching || execute || hl_out || take || jump2) assume (!(run_line_q && !(run_sw || eor_reboot) && !running));
    always_ff @(posedge clk) if (past && rst_n && $past(rst_n)) begin
        assert (!(fetching && execute));                    // a word is a fetch or an execution
        // Inductive invariants of the sequencer.
        assert (!(execute && next_is_fetch) || tail);
        assert (!(next_is_fetch && (hl_out || take || fetching)));
        assert (!(hl_out && (execute || take || jump2)));
        assert (!jump2 || take || tail);                    // STOP may clear execute first
        assert (!(next_is_fetch && jump2) || tail);
        assert (!(fetching && take) || (decoded && ir[7:6] == 2'd1 && !ir[0]));
        assert (!(fetching && jump2));
        assert (!execute || !memory_op);
        assert (!fetching || word_select || strobe4);
        assert (!(fetching && hl_out));
        assert (!(ex_strobe && input_strobe));
        assert ($onehot0({ex_strobe, input_strobe, wr[7]}));
        // The program writes memory only in the word addressed by HL. The undefined
        // code 076 puts its own operand byte back, and the
        // decoder is already on in the gap after a fetch, when nothing is clocked in.
        if (mem_write && !ext_write && !acquire && ir != 8'o076) assert (hl_out && word_select);
        cover (instruction_end && jump2);
        cover (mem_write && !ext_write);
    end
`endif
endmodule
