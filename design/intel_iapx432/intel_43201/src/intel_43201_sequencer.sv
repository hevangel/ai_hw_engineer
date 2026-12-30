// iAPX 43201 microprogram sequencer: turns each decoded instruction into microinstructions
// for the 43202: length, branch reference and operand addresses from the decoder's record,
// then the operator's routine from the ROM.
// The interface is this project's own: spec/chip_interface.md, sections 2 to 5.
//
// One microinstruction at a time: the next one starts after the 43202 has reported that the
// last is finished. Between instructions the instruction buffer is filled first.
//
// After a fault the ID of the operator goes to W4 and the fault microprogram starts. The
// 43202 answers with class 3 if that cannot go on; then the sequencer stops until the 43202
// names a new instruction pointer. Before an instruction COND asks for a trace event.
// ASSUMPTION: the ID is 0 for a fault of a trace event or of the decoder, B43.
module intel_43201_sequencer (
`ifdef FORMAL
    output logic [3:0]   f_state_o,
    output logic [2:0]   f_depth_o,
    output logic         f_sent_o,
    output logic [1:0]   f_step_o,
    output logic [6:0]   f_need_o,
    output logic [11:0]  f_pc_o,
    output logic [15:0]  f_word_o,
`endif
    input  logic         clk,
    input  logic         rst_n,

    // From and to intel_43201_decoder and intel_43201_fetch
    output logic         restart_o,        // new instruction stream ...
    output logic [3:0]   ip_low_o,         // ... at this bit of its first 2 bytes
    input  logic         valid_i,          // an instruction; the inputs up to index_disp_i hold it
    output logic         ready_o,
    input  logic [8:0]   length_i,
    input  logic         undefined_i,
    input  logic         fetch_fault_i,
    input  logic         fetch_error_i,
    input  logic [7:0]   operator_i,
    input  logic [8:0]   size_i,
    input  logic [8:0]   opnd_i,
    input  logic         branch_i,
    input  logic         absolute_i,
    input  logic [15:0]  target_i,
    input  logic [5:0]   mode_i,
    input  logic [5:0]   sel_mode_i,
    input  logic [23:0]  sel_as_i,
    input  logic [47:0]  sel_disp_i,
    input  logic [47:0]  direct_i,
    input  logic [5:0]   base_kind_i,
    input  logic [23:0]  base_as_i,
    input  logic [47:0]  base_disp_i,
    input  logic [5:0]   index_kind_i,
    input  logic [23:0]  index_as_i,
    input  logic [47:0]  index_disp_i,
    input  logic         fetch_i,          // the instruction buffer wants 4 bytes
    output logic         fetch_ready_o,
    output logic         code_end_o,       // answer to that: there are no more

    // Known to the 43201 itself
    input  logic         message_i,
    input  logic         alarm_i,

    // Pins between the two chips
    output logic [15:0]  ui_o,
    input  logic [6:0]   is_i,

    output logic         stopped_o,        // waits for a new instruction pointer
    output logic         unbuilt_o         // because the instruction has no routine yet
);
    localparam logic [3:0] StStop    = 4'd0;
    localparam logic [3:0] StFetch   = 4'd1;  // FETCH sent
    localparam logic [3:0] StNext    = 4'd2;  // between instructions
    localparam logic [3:0] StLength  = 4'd3;  // second word of LEN
    localparam logic [3:0] StBranch  = 4'd4;  // BREF
    localparam logic [3:0] StTarget  = 4'd5;  // its second word
    localparam logic [3:0] StForm    = 4'd6;  // first word of FORM, or no more operands
    localparam logic [3:0] StHead    = 4'd7;  // first extension word
    localparam logic [3:0] StField   = 4'd8;  // the others
    localparam logic [3:0] StRoutine = 4'd9;  // word_q is a first word
    localparam logic [3:0] StSecond  = 4'd10; // word_q is an extension word
    localparam logic [3:0] StEnd     = 4'd11; // END or FAULT sent
    localparam logic [3:0] StFault   = 4'd12; // second word of FAULT
    localparam logic [3:0] StLoad    = 4'd13; // read a first word
    localparam logic [3:0] StNote    = 4'd14; // second word of LIT16: the operator

    localparam logic [15:0] UiFault = 16'h0300, UiFetch = 16'hF300, UiNote = 16'h5400;    // LIT16 W4
    localparam logic [15:0] Displacement = 16'h0400, BusError = 16'h0600; // [pp.12-10, 12-11]
    // ASSUMPTION A8: an undefined opcode is an Instruction Fetch Fault, before any operand.

    logic [3:0]  state_q;
    logic [15:0] ui_q, word_q;
    logic        sent_q;                   // ui_q is a word: READY does not know it yet
    logic [11:0] pc_q;                     // word after word_q
    logic [11:0] stack_q [4];
    logic [2:0]  depth_q;
    logic [1:0]  step_q;                   // operands dealt with
    logic [6:0]  need_q;                   // words of this FORM still to come
    logic        unbuilt_q;
    logic [7:0]  operator_q;               // that executes, 0 if none

    // -------------------------------------------------------------- the 43202
    logic       settled, broken, stuck;    // finished; with a fault; and nothing can follow
    logic [4:0] class_now;
    assign class_now = is_i[4:0];
    assign settled   = is_i[6] && !sent_q;
    assign stuck     = class_now == 5'd3;
    assign broken    = (class_now == 5'd1 || class_now == 5'd2 || class_now == 5'd3);

    // -------------------------------------------------------------- microprogram
    logic        known, flow;
    logic [1:0]  last_kind;
    logic [11:0] entry, fault_entry, trace_entry, timeout_entry;
    logic        time_up;                  // the service period has ended: class 5
    logic [15:0] rom_word;
    logic        condition, conditional, two_words;
    logic        undecoded;                // no operator to execute
    assign undecoded = undefined_i || fetch_fault_i || fetch_error_i;
    intel_43201_rom u_rom (
        .operator_i(undecoded ? 8'd0 : operator_i), .known_o(known), .flow_o(flow), .kind_o(last_kind), .entry_o(entry),
        .fault_o(fault_entry), .trace_o(trace_entry), .timeout_o(timeout_entry), .addr_i(pc_q), .word_o(rom_word));

    // Operator ID# of the manual [pp.10-2 to 10-8]: the three branches with a branch reference have
    // none, and the numbers leave out 221.
    logic [7:0]  operator_id;
    always_comb begin
        if (operator_q <= 8'd172)      operator_id = operator_q;
        else if (operator_q <= 8'd175) operator_id = 8'd0;
        else if (operator_q == 8'd224) operator_id = 8'd222;
        else                           operator_id = operator_q - 8'd3;
    end

    always_comb begin
        unique case (word_q[3:0] & {4{!word_q[13]}} | word_q[11:8] & {4{word_q[13]}})   // FAULT or BC
            4'd0:    condition = 1'b1;
            4'd1:    condition = is_i[5];
            4'd2:    condition = !is_i[5];
            4'd3:    condition = message_i;
            4'd4:    condition = alarm_i;
            default: condition = 1'b0;
        endcase
    end
    assign conditional = word_q[15:12] == 4'h3;
    // LIT16, LITH; EXT, INS; loads and stores; RES and SEL. FAULT is dealt with before.
    assign two_words   = word_q[15:12] == 4'h5 || word_q[15:13] == 3'b100 || word_q[15:9] == 7'b1010000;

    // -------------------------------------------------------------- operands
    logic [1:0]  count, n;                 // number of operands; the one of this step, from 0
    logic        swapped;
    logic [2:0]  place, size;
    logic [1:0]  r;                        // its data reference, from 0
    logic        stacked, last;
    logic        same;                     // an operand before it has this reference
    logic [1:0]  same_as;
    logic [15:0] head, field;
    logic [6:0]  need;
    assign count   = size_i[8:6] != 3'd0 ? 2'd3 : size_i[5:3] != 3'd0 ? 2'd2 : size_i[2:0] != 3'd0 ? 2'd1 : 2'd0;
    // The value nearest to the top is popped first [p.7-25].
    assign swapped = opnd_i[2:0] == 3'd5;
    assign n       = swapped && step_q == 2'd0 ? 2'd1 : swapped && step_q == 2'd1 ? 2'd0 : step_q;
    assign last    = step_q + 2'd1 == count;
    always_comb begin
        unique case (n)
            2'd0:    {place, size} = {opnd_i[2:0], size_i[2:0]};
            2'd1:    {place, size} = {opnd_i[5:3], size_i[5:3]};
            default: {place, size} = {opnd_i[8:6], size_i[8:6]};
        endcase
        same    = 1'b0;
        same_as = 2'd1;
        if (n == 2'd2 && opnd_i[5:3] == place) {same, same_as} = {1'b1, 2'd2};
        if (n != 2'd0 && opnd_i[2:0] == place) {same, same_as} = {1'b1, 2'd1};
    end
    assign stacked = place[2];
    assign r       = place[1:0] - 2'd1;

    // [15] same address, [14] stack, [13:12] use, [11] fetch at once, [10:8] length, rest: reference
    logic [2:0] length_code;
    assign length_code = size - 3'd1;
    always_comb begin
        head = {2'b00, last ? last_kind : 2'd0, !last, length_code, index_kind_i[2*r +: 2], base_kind_i[2*r +: 2],
                sel_mode_i[2*r +: 2], mode_i[2*r +: 2]};
        if (stacked)   head = {2'b01, head[13:8], 8'h00};
        else if (same) head = {2'b10, head[13:8], 6'd0, same_as};
        need = stacked || same ? 7'd0
             : {head[7], head[7:6] == 2'd3, head[5], head[5:4] == 2'd3, head[1:0] != 2'd3, head[3:2] == 2'd3,
                head[3:2] != 2'd1};
        if      (need_q[0]) field = {8'h00, sel_as_i[8*r +: 8]};
        else if (need_q[1]) field = sel_disp_i[16*r +: 16];
        else if (need_q[2]) field = direct_i[16*r +: 16];
        else if (need_q[3]) field = {8'h00, base_as_i[8*r +: 8]};
        else if (need_q[4]) field = base_disp_i[16*r +: 16];
        else if (need_q[5]) field = {8'h00, index_as_i[8*r +: 8]};
        else                field = index_disp_i[16*r +: 16];
    end

    // --------------------------------------------------------------
    logic to_memory;                       // the last operand is a result that goes there [p.12-6]
    assign to_memory     = last_kind != 2'd0 && (count == 2'd3 ? !opnd_i[8] : count == 2'd2 ? !opnd_i[5]
                                                 : count == 2'd1 && !opnd_i[2]);
    // The buffer first: the decoder may be waiting for it.
    assign time_up       = settled && class_now == 5'd5;
    assign fetch_ready_o = state_q == StNext && settled && !broken && !time_up;
    assign code_end_o    = state_q == StFetch && settled && class_now == 5'd4;
    assign restart_o     = (state_q == StStop || state_q == StEnd) && settled && class_now[4];
    assign ip_low_o      = class_now[3:0];
    // The record is not needed after the last operand is formed. Once per instruction.
    assign ready_o       = state_q == StForm && step_q == count;

    always_ff @(posedge clk) begin
        ui_q   <= 16'h0000;
        sent_q <= 1'b0;
        unique case (state_q)
            StStop: if (restart_o) begin
                state_q   <= StNext;
                unbuilt_q <= 1'b0;
            end
            StFetch: if (settled) state_q <= StNext;
            StNext: if (time_up) begin                               // instead of the next instruction
                operator_q <= 8'd0;
                step_q     <= 2'd0;
                depth_q    <= 3'd0;
                pc_q       <= timeout_entry;
                state_q    <= StLoad;
            end else if (settled && !fetch_i && valid_i) begin
                step_q     <= 2'd0;
                depth_q    <= 3'd0;
                operator_q <= undecoded || is_i[5] ? 8'd0 : operator_i;
                if (is_i[5]) begin                                   // a trace event comes first
                    pc_q    <= trace_entry;
                    state_q <= StLoad;
                end else if (undecoded) begin
                    {ui_q, sent_q} <= {UiFault, 1'b1};
                    state_q        <= StFault;
                end else if (!known) begin
                    unbuilt_q <= 1'b1;
                    state_q   <= StStop;
                end else begin
                    {ui_q, sent_q} <= {14'h3D00, to_memory, flow, 1'b1};
                    state_q        <= StLength;
                end
            end else if (settled && fetch_i) begin
                {ui_q, sent_q} <= {UiFetch, 1'b1};
                state_q        <= StFetch;
            end
            StLength: begin
                {ui_q, sent_q} <= {7'd0, length_i, 1'b1};
                state_q        <= branch_i ? StBranch : StForm;
            end
            StBranch: if (settled) begin
                {ui_q, sent_q} <= {15'h7A80, absolute_i, 1'b1};
                state_q        <= StTarget;
            end
            StTarget: begin
                {ui_q, sent_q} <= {target_i, 1'b1};
                state_q        <= StForm;
            end
            StForm: if (step_q == count) begin
                pc_q    <= entry;
                state_q <= StLoad;
            end else if (settled) begin
                {ui_q, sent_q} <= {10'h2C0, n + 2'd1, 4'h0, 1'b1};
                state_q        <= StHead;
            end
            StHead: begin
                {ui_q, sent_q} <= {head, 1'b1};
                need_q         <= need;
                state_q        <= need == 7'd0 ? StForm : StField;
                if (need == 7'd0) step_q <= step_q + 2'd1;
            end
            StField: begin
                {ui_q, sent_q} <= {field, 1'b1};
                need_q         <= need_q & (need_q - 7'd1);
                if ((need_q & (need_q - 7'd1)) == 7'd0) begin
                    step_q  <= step_q + 2'd1;
                    state_q <= StForm;
                end
            end
            StLoad: begin
                word_q  <= rom_word;
                pc_q    <= pc_q + 12'd1;
                state_q <= StRoutine;
            end
            StRoutine: begin
                state_q <= StLoad;
                unique casez (word_q[15:8])
                    8'h00: ;                                         // NOP
                    8'h01: begin                                     // RET
                        pc_q    <= stack_q[depth_q[1:0] - 2'd1];
                        depth_q <= depth_q - 3'd1;
                    end
                    8'b0001_????: pc_q <= word_q[11:0];              // JMP
                    8'b0010_????: begin                              // CALL
                        stack_q[depth_q[1:0]] <= pc_q;
                        depth_q               <= depth_q + 3'd1;
                        pc_q                  <= word_q[11:0];
                    end
                    default: if (!settled) state_q <= StRoutine;
                    else if (conditional) begin                      // BC
                        if (condition) pc_q <= pc_q + {{4{word_q[7]}}, word_q[7:0]};
                    end else if (word_q[15:8] == 8'h03) begin        // FAULT
                        pc_q   <= pc_q + 12'd1;
                        word_q <= rom_word;
                        if (condition) begin
                            {ui_q, sent_q} <= {UiFault, 1'b1};
                            state_q        <= StSecond;
                        end
                    end else begin
                        {ui_q, sent_q} <= {word_q, 1'b1};
                        if (two_words) begin
                            word_q  <= rom_word;
                            pc_q    <= pc_q + 12'd1;
                            state_q <= StSecond;
                        end
                        if (word_q[15:8] == 8'h02) state_q <= StEnd;
                    end
                endcase
            end
            StSecond: begin
                {ui_q, sent_q} <= {word_q, 1'b1};
                state_q        <= StLoad;
            end
            StEnd: if (settled) state_q <= StNext;
            StFault: begin
                {ui_q, sent_q} <= {fetch_error_i ? BusError : Displacement, 1'b1};
                state_q        <= StEnd;
            end
            default: begin                 // StNote
                {ui_q, sent_q} <= {8'h00, operator_id, 1'b1};
                pc_q           <= fault_entry;
                depth_q        <= 3'd0;
                state_q        <= StLoad;
            end
        endcase
        // A fault ends the instruction, wherever its microprogram is.
        if (settled && broken && state_q != StStop) begin
            {ui_q, sent_q} <= stuck ? 17'd0 : {UiNote, 1'b1};
            state_q        <= stuck ? StStop : StNote;
        end

        if (!rst_n) begin
            state_q   <= StStop;
            ui_q      <= 16'h0000;
            sent_q    <= 1'b0;
            depth_q   <= 3'd0;
            unbuilt_q <= 1'b0;
        end
    end

`ifdef FORMAL
    assign f_state_o = state_q;
    assign f_depth_o = depth_q;
    assign f_sent_o  = sent_q;
    assign f_step_o  = step_q;
    assign f_need_o  = need_q;
    assign f_pc_o    = pc_q;
    assign f_word_o  = word_q;
`endif

    assign ui_o      = ui_q;
    assign stopped_o = state_q == StStop && settled;
    assign unbuilt_o = unbuilt_q;

endmodule
