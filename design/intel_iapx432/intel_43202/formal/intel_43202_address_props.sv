// The address unit with any operations and any memory: no access leaves the part of the
// object, table or directory that it belongs to, none lacks the right it needs, and each
// access waits for its answer. The bounds are taken from the object registers, the cache and
// the access descriptors, not from the checks of the unit. That those hold what the
// descriptors in memory say is the subject of the simulation.
//
// Task prove holds for any length of time. Task cover starts in any state that the proved
// properties allow and shows that every kind of access can still happen in them.
//
// The properties form six groups, G1 to G6, each proved by a task of its own for speed.
`ifdef COVER
`define START 1'b1
`else
`define START 1'b0
`endif
`ifdef G1
`define C1(x) assert (x);
`elsif COVER
`define C1(x) assume (x);
`else
`define C1(x) if (!(x)) broken[1] = 1'b1;
`endif
`ifdef G2
`define C2(x) assert (x);
`elsif COVER
`define C2(x) assume (x);
`else
`define C2(x) if (!(x)) broken[2] = 1'b1;
`endif
`ifdef G3
`define C3(x) assert (x);
`elsif COVER
`define C3(x) assume (x);
`else
`define C3(x) if (!(x)) broken[3] = 1'b1;
`endif
`ifdef G4
`define C4(x) assert (x);
`elsif COVER
`define C4(x) assume (x);
`else
`define C4(x) if (!(x)) broken[4] = 1'b1;
`endif
`ifdef G5
`define C5(x) assert (x);
`elsif COVER
`define C5(x) assume (x);
`else
`define C5(x) if (!(x)) broken[5] = 1'b1;
`endif
`ifdef G6
`define C6(x) assert (x);
`elsif COVER
`define C6(x) assume (x);
`else
`define C6(x) if (!(x)) broken[6] = 1'b1;
`endif
module intel_43202_address_props (
    input logic        clk,
    input logic        rst_n,
    input logic        op_valid,
    input logic [3:0]  op, reg_no,
    input logic [1:0]  operand, part, mode,
    input logic [2:0]  length,
    input logic        half, change, test, base, ict,
    input logic [4:0]  kind,
    input logic [15:0] selector, disp,
    input logic [31:0] ad,
    input logic [79:0] wdata,
    input logic        ready, answer, error,
    input logic [79:0] rdata
);
    logic         op_ready, done, fault, req, other, write, rmw;
    logic [79:0]  result, data;
    logic [15:0]  code, fsel, fdisp;
    logic [2:0]   req_length;
    logic [1:0]   modifier;
    logic [23:0]  addr;
    logic [4:0]   state, next;
    logic         waiting, f_change, f_half, fin_write, fin_other, r_valid;
    logic [3:0]   f_op;
    logic [1:0]   f_part, f_operand, f_mode;
    logic [15:0]  f_selector, table_length, mark_bits;
    logic [25:0]  f_addr;
    logic [2:0]   f_length, fin_length;
    logic [145:0] r;
    logic [66:0]  o;
    logic [31:0]  f_ad;
    logic [23:0]  table_base, mark_addr, slot_addr;
    logic [11:0]  seg, rec_length;
    logic [3:0]   rec_valid, rec_read, rec_write;
    logic [95:0]  rec_addr;
    logic         slot_valid, slot_write;
    intel_43202_address #(.OBJECT_ENTRIES(1), .TABLE_ENTRIES(1)) dut (
        .f_state_o(state), .f_next_o(next), .f_wait_o(waiting), .f_op_o(f_op), .f_part_o(f_part),
        .f_operand_o(f_operand), .f_mode_o(f_mode), .f_change_o(f_change), .f_half_o(f_half),
        .f_selector_o(f_selector), .f_addr_o(f_addr), .f_length_o(f_length), .f_fin_length_o(fin_length),
        .f_fin_write_o(fin_write), .f_fin_other_o(fin_other), .f_reg_o(r), .f_reg_valid_o(r_valid),
        .f_last_o(o), .f_ad_o(f_ad), .f_table_o(table_base), .f_table_length_o(table_length), .f_seg_o(seg),
        .f_mark_addr_o(mark_addr), .f_mark_bits_o(mark_bits), .f_rec_valid_o(rec_valid), .f_rec_read_o(rec_read),
        .f_rec_write_o(rec_write), .f_rec_addr_o(rec_addr), .f_rec_length_o(rec_length),
        .f_slot_valid_o(slot_valid), .f_slot_write_o(slot_write), .f_slot_addr_o(slot_addr),
        .clk, .rst_n, .op_valid_i(op_valid), .op_ready_o(op_ready), .op_i(op), .reg_i(reg_no),
        .operand_i(operand), .part_i(part), .length_i(length), .mode_i(mode), .half_i(half),
        .change_i(change), .test_i(test), .type_i(kind), .base_i(base), .ict_i(ict),
        .selector_i(selector), .disp_i(disp), .ad_i(ad), .data_i(wdata),
        .done_o(done), .data_o(result), .fault_o(fault), .fault_code_o(code), .fault_selector_o(fsel),
        .fault_disp_o(fdisp), .req_valid_o(req), .req_ready_i(ready), .req_other_o(other),
        .req_write_o(write), .req_rmw_o(rmw), .req_length_o(req_length), .req_modifier_o(modifier),
        .req_addr_o(addr), .req_data_o(data), .rsp_valid_i(answer), .rsp_error_i(error), .rsp_data_i(rdata));

    localparam logic [4:0] Env = 5'd1, AdRead = 5'd2, Table = 5'd4, TabLow = 5'd5, TabHigh = 5'd6, OdLow = 5'd10, OdHigh = 5'd11,
        Operand = 5'd14,
        Record = 5'd15, Part = 5'd16, Done = 5'd20, Final = 5'd17, MarkRd = 5'd18, MarkWr = 5'd19, TabLoad = 5'd8, Move = 5'd21;
    localparam logic [3:0] Form = 4'd0, Get = 4'd1, Put = 4'd2, Select = 4'd3, Resolve = 4'd4, Load = 4'd5,
        Store = 4'd6, Copied = 4'd7;

    logic started = `START, open;     // open: an access waits for its answer
    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (req && ready) open <= 1'b1;
        if (answer)       open <= 1'b0;
        if (!rst_n)       open <= 1'b0;
    end
    always_comb begin
        if (!started) assume (!rst_n);
        assume (!(answer && !open));
        assume (length <= 3'd4);
        assume (op <= 4'd14);
        assume (mode <= 2'd2);
    end

    // ------------------------------------- the register in use, in plain numbers
    logic         r_ict, r_allocated, r_usable, r_data, r_access, r_read, r_write;
    logic [26:0]  at, bytes, r_first, r_end, a_first, a_end, o_first, o_end;
    assign {r_ict, r_allocated} = r[145:144];
    assign {r_usable, r_data, r_access, r_read, r_write} = r[142:138];
    assign r_first = {2'b00, r[24:0]};                              // data part
    assign r_end   = r_first + {11'd0, r[64:49]} + 27'd1;
    assign a_end   = {{2{r[89]}}, r[89:65]};                        // access part: up to the fence
    assign a_first = a_end - {11'd0, r[105:90]} - 27'd1;
    assign o_first = {2'b00, o[26:2]};                              // object of a data operand
    assign o_end   = o_first + {11'd0, o[66:51]} + 27'd1;
    function automatic logic [26:0] size(input logic [2:0] l);
        size = l == 3'd4 ? 27'd10 : 27'd1 << l;
    endfunction
    assign at    = {f_addr[25], f_addr};
    assign bytes = size(fin_length);

    logic env, through, before, writes;
    logic [6:0] n7;
    assign env     = state == AdRead || ((state == MarkRd || state == MarkWr) && next == AdRead);
    assign before  = state == Final || ((state == MarkRd || state == MarkWr) && next == Final);
    assign through = before && f_part != 2'd2 && (f_op == Load || f_op == Store);
    assign writes  = f_op == Store || f_half;

    logic shadow_write, shadow_read, slot_may;
    logic [23:0] shadow_addr;
    logic [2:0]  shadow_length;
    logic        shadow;
    (* anyconst *) logic [1:0] n;
    always_ff @(posedge clk) begin
        if (state == Record && f_operand == n) begin
            shadow        <= 1'b1;
            shadow_addr   <= f_addr[23:0];
            shadow_length <= f_length;
            shadow_write  <= f_ad[19] && f_mode != 2'd0;
            shadow_read   <= f_ad[18] && f_mode != 2'd1;
        end
        if (state == AdRead && answer && !error && f_op == Select) slot_may <= r_write || f_selector[1:0] == 2'd0;
        if (!rst_n) shadow <= 1'b0;
    end

    // State for the marks and for what must stay from one clock to the next
    logic [15:0] old;
    logic        past = `START;
    logic        p_held, p_error, p_done, p_write;
    logic [23:0] p_addr;
    logic [2:0]  p_length;
    logic [79:0] p_data;
    logic [6:1]  broken, was_broken = 6'd0;
    always_ff @(posedge clk) begin
        if (state == MarkRd && answer) old <= rdata[15:0];
        past    <= started && rst_n;
        p_held  <= req && !ready;
        p_error <= answer && error;
        p_done  <= done;
        {p_write, p_addr, p_length, p_data} <= {write, addr, req_length, data};
        was_broken <= broken;
    end
    // The groups that this task does not prove held one clock earlier; their own tasks prove
    // that. Together that is one induction over all groups.
    always_comb assume (was_broken == 6'd0);

    always_comb begin
      broken = 6'd0;
      if (started && rst_n) begin
        `C1(!(req && open))
        `C1(waiting == open)
        if (state != 5'd0) `C1(f_length <= 3'd4)
        // Which operation can be in which state
        `C1(state <= 5'd21)
        if (state == Env)                       `C1(f_op == Form || f_op == Select)
        if (state == Operand || state == Record) `C1(f_op == Form)
        if (state == Part)                      `C1(f_op == Load || f_op == Store || f_op == 4'd11)
        if (state == Move)                      `C1(f_op == 4'd14)
        if (state == MarkRd || state == MarkWr)
            `C1(next == AdRead || next == TabLoad || next == Record || next == Final || (next == Done && f_op == Copied))
        `C1(!waiting || env || before || state == TabLow || state == TabHigh || state == OdLow || state == OdHigh
                || state == MarkRd || state == MarkWr)

        if (state == TabLow || state == OdLow)   `C1(f_addr < 26'h2010000)
        if (state == TabHigh || state == OdHigh) `C1(f_addr < 26'h2010008)
        // An access under way has passed the check of its address.
        if (waiting && (state == TabLow || state == TabHigh || state == OdLow || state == OdHigh))
            `C1({1'b0, f_addr} + 27'd7 < 27'h1000000)

        // The descriptor behind an access selector
        if (env) begin
            `C2(r_valid && r_allocated && r_usable && !r_ict && r_access)
            `C2($signed(at) >= $signed(a_first) && $signed(at) + 4 <= $signed(a_end))
            `C2(at[26:24] == 3'd0 && (f_selector[1:0] == 2'd0 || r_read))
            `C2(!f_change || f_selector[1:0] == 2'd0 || r_write)
            `C2(f_op == Form || f_op == Select)
        end
        // Through a register
        if (through) begin
            `C3(r_valid && fin_other == (f_part == 2'd3) && at[26:24] == 3'd0 && at + bytes <= 27'h1000000)
            if (f_part == 2'd1) begin
                `C3(r_allocated && r_usable && !r_ict && r_access && fin_length == 3'd2)
                `C3($signed(at) >= $signed(a_first) && $signed(at) + 4 <= $signed(a_end))
            end else begin
                `C3(at >= r_first && at + bytes <= r_end)
                if (f_part == 2'd3) `C3(r_ict && !at[0] && fin_length == 3'd1 && (writes ? r_write : r_read))
                else                `C3(r_allocated && r_usable && !r_ict && r_data)
            end
        end
        // A data operand: inside the object, and with the right of its descriptor
        if (f_op == Form && ((state >= Table && state <= Record) || ((state == MarkRd || state == MarkWr) && next != AdRead)))
            `C4((f_mode == 2'd0 || f_ad[19]) && (f_mode == 2'd1 || f_ad[18]) && f_ad[0])
        if (state == Record || ((state == MarkRd || state == MarkWr) && next == Record)) begin
            `C4(at >= o_first && at + size(f_length) <= o_end && at[26:24] == 3'd0
                && at + size(f_length) <= 27'h1000000)
            `C4((f_mode == 2'd0 || f_ad[19]) && (f_mode == 2'd1 || f_ad[18]) && f_ad[0] && f_op == Form)
        end
        if (rec_valid[n]) begin
            `C5({3'd0, shadow_addr} + size(shadow_length) <= 27'h1000000)
            `C5(shadow && rec_addr[24*n +: 24] == shadow_addr && rec_length[3*n +: 3] == shadow_length)
            `C5((!rec_write[n] || shadow_write) && (!rec_read[n] || shadow_read))
        end
        if (before && (f_op == Get || f_op == Put) && f_operand == n) begin
            `C5(shadow && at[23:0] == shadow_addr && at[26:24] == 3'd0 && fin_length == shadow_length && !fin_other)
            `C5(fin_write || f_half ? shadow_write : shadow_read)
        end
        if (before && (f_op == Get || f_op == Put)) `C5(fin_write == (f_op == Put) && rec_valid[f_operand])
        // SLOT
        if (slot_valid && slot_write) `C5(slot_may)
        if (before && (f_op == Load || f_op == Store)) `C5(fin_write == (f_op == Store))
        if (before && (f_op == Load || f_op == Store) && f_part == 2'd2)
            `C5(slot_valid && at[23:0] == slot_addr && at[26:24] == 3'd0 && fin_length == 3'd2 && !fin_other
                    && (!writes || slot_write))
        if (before && state != Final) `C5(f_op == Load || f_op == Store)
        if (before) `C5(f_op == Get || f_op == Put || f_op == Load || f_op == Store)
        // Descriptors: inside the object table, inside the directory
        if (state == TabLow || state == TabHigh) begin
            `C6(r_valid && r_data && {1'b0, f_addr} >= r_first + (state == TabHigh ? 27'd8 : 27'd0))
            `C6({1'b0, f_addr} + (state == TabHigh ? 27'd8 : 27'd16) <= r_end)
        end
        if (state == OdLow || state == OdHigh) begin
            `C6(f_addr >= {2'b00, table_base} + (state == OdHigh ? 26'd8 : 26'd0))
            `C6({1'b0, f_addr} + (state == OdHigh ? 27'd8 : 27'd16)
                    <= {3'b000, table_base} + {11'd0, table_length} + 27'd1)
        end
        if (state == TabLoad || state == MarkRd || state == MarkWr || state == AdRead || state == Env) `C6(!done)
        // All a descriptor ever sees of this unit: Accessed, Altered, Copied
        if (state == MarkRd || state == MarkWr) begin
            `C1(mark_bits == 16'h0080 || mark_bits == 16'h00C0 || (mark_bits == 16'h0100 && f_op == Copied))
            if (req) `C1(rmw && req_length == 3'd1 && !other)
        end
        if (req && write) `C1(state == Final || state == MarkWr)
        if (req && state != Final && state != MarkRd && state != MarkWr) `C1(!rmw && !write && !other)
        // Marks: what is written is what was read, with bits added
        if (state == MarkWr) `C1(data[15:0] == (old | mark_bits) && addr == mark_addr)
        // A request stays until it is taken; a fault ends the accesses of an operation.
        if (past && p_held)  `C1(req && {write, addr, req_length, data} == {p_write, p_addr, p_length, p_data})
        if (past && p_error) `C1(done && fault && code == 16'h0600)
        if (past && p_done)  `C1(op_ready && !req)
      end
    end

    always_ff @(posedge clk) if (past && rst_n) begin
        cover (done && !fault && $past(state == Final) && f_op == Put);
        cover (done && !fault && $past(state == Final) && f_op == Get && f_half);
        cover (done && !fault && $past(state == Final) && f_op == Store && f_part == 2'd0);
        cover (done && !fault && $past(state == Final) && f_op == Store && f_part == 2'd1);
        cover (done && !fault && $past(state == Final) && f_op == Store && f_part == 2'd2);
        cover (done && !fault && $past(state == Final) && f_op == Store && f_part == 2'd3);
        cover (done && !fault && $past(state == AdRead) && f_op == Select && f_change && f_selector[1:0] == 2'd3);
        cover (done && !fault && $past(state == Record));
        cover (state == OdHigh && answer && !error);
        cover (done && !fault && f_op == 4'd13);
        cover (state == Move && r_valid);
        cover (state == TabLoad && $past(state == MarkWr));
        cover (done && fault && code == 16'h6080);
    end
endmodule
