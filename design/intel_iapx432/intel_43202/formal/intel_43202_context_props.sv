// The operand stack behaves as a stack, whichever part of it is in the register, and both
// pointers move only as an instruction says. A fault drops the new instruction pointer; one
// that comes before the operation brings back the old stack, others leave it for the handler.
//
// One double-byte of the stack, at an arbitrary even place, is watched: what the last push
// left there is what a pop or a read of the top returns. The memory is a model that answers
// at any time, with an error or without.
module intel_43202_context_props (
    input logic        clk,
    input logic        rst_n,
    input logic        op_valid,
    input logic [2:0]  op,
    input logic [2:0]  length,
    input logic [79:0] data,
    input logic        mem_ready, mem_done, mem_fault,
    input logic [79:0] mem_rdata,
    input logic        len, len_flow, target, target_absolute, jump, finish, cancel, cancel_early, set_sp, set_ip,
    input logic        set_flow, change_sp,
    input logic [15:0] len_bits, target_value, set_value,
    input logic [31:0] jump_value
);
    (* anyconst *) logic [16:0] context_length, code_length;
    (* anyconst *) logic [15:0] place;     // of the watched double-byte
    logic        op_ready, done, fault, mem_fail, mem_valid, mem_write, step_fault, jumped, tos_valid, tos_valid_before;
    logic [79:0] result, mem_wdata;
    logic [15:0] fault_code, mem_disp, step_code, ip, next_ip, following, sp, sp_before, tos;
    logic [31:0] target_out;
    logic [2:0]  mem_length;
    logic [1:0]  f_state;
    logic [2:0]  f_op;
    logic [15:0] f_sp_saved;
    logic [16:0] f_tos_saved;
    logic [2:0]  f_length;
    logic [16:0] f_next;
    intel_43202_context dut (
        .f_state_o(f_state), .f_sp_saved_o(f_sp_saved), .f_tos_saved_o(f_tos_saved), .f_op_o(f_op),
        .f_length_o(f_length), .f_next_o(f_next),
        .clk, .rst_n, .context_length_i(context_length), .code_length_i(code_length), .op_valid_i(op_valid),
        .op_ready_o(op_ready), .op_i(op), .length_i(length), .data_i(data), .done_o(done), .data_o(result),
        .fault_o(fault), .fault_code_o(fault_code), .mem_fault_o(mem_fail), .mem_valid_o(mem_valid),
        .mem_ready_i(mem_ready), .mem_write_o(mem_write), .mem_length_o(mem_length), .mem_disp_o(mem_disp),
        .mem_data_o(mem_wdata), .mem_done_i(mem_done), .mem_fault_i(mem_fault), .mem_data_i(mem_rdata),
        .len_i(len), .len_flow_i(len_flow), .len_bits_i(len_bits), .target_i(target),
        .target_absolute_i(target_absolute), .target_value_i(target_value), .jump_i(jump),
        .jump_value_i(jump_value), .end_i(finish), .step_fault_o(step_fault), .step_code_o(step_code),
        .cancel_i(cancel), .cancel_early_i(cancel_early), .set_sp_i(set_sp), .set_ip_i(set_ip), .set_flow_i(set_flow),
        .change_sp_i(change_sp),
        .set_value_i(set_value), .ip_o(ip), .next_ip_o(next_ip), .jumped_o(jumped), .target_o(target_out),
        .sp_o(sp), .following_o(following), .tos_valid_o(tos_valid), .tos_o(tos), .sp_before_o(sp_before),
        .tos_valid_before_o(tos_valid_before));

    function automatic logic [16:0] size_of(input logic [2:0] c);       // in memory
        size_of = c == 3'd0 ? 17'd1 : c == 3'd1 ? 17'd2 : c == 3'd2 ? 17'd4 : c == 3'd3 ? 17'd8 : 17'd10;
    endfunction
    function automatic logic [16:0] room_of(input logic [2:0] c);       // on the stack
        room_of = c == 3'd0 ? 17'd2 : size_of(c);
    endfunction
    // The watched double-byte of a value that lies at this place
    function automatic logic [15:0] piece(input logic [79:0] v, input logic [15:0] from);
        logic [3:0] offset;
        offset = place[3:0] - from[3:0];
        piece  = v[{offset[3:1], 4'd0} +: 16];
    endfunction
    function automatic logic holds(input logic [15:0] from, input logic [16:0] bytes);
        holds = place >= from && {1'b0, place} < {1'b0, from} + bytes;
    endfunction

    logic        started = 1'b0;
    logic        loaded = 1'b0;                        // the stack pointer has a value
    logic        pending = 1'b0, p_write = 1'b0;       // an access is under way
    logic [15:0] p_disp = 16'd0;
    logic [2:0]  p_length = 3'd0;
    logic [79:0] p_data = 80'd0;
    logic [15:0] cell_ = 16'd0;                        // the watched double-byte in memory
    logic        known = 1'b0;                         // it was pushed, and is still on the stack
    logic [15:0] value = 16'd0;
    logic        running = 1'b0;                       // operation accepted, no done yet
    logic [2:0]  r_op = 3'd0;
    logic [2:0]  r_length = 3'd0;
    logic [79:0] r_data = 80'd0;
    logic [15:0] r_sp = 16'd0;                         // stack pointer before it
    logic        r_tos = 1'b0;
    logic        wrote = 1'b0;                         // more than the register was stored
    logic [16:0] most;                                 // greatest stack pointer (B35)
    assign most = context_length > 17'd65535 ? 17'd65535 : context_length;
    logic        accept;
    assign accept = op_valid && op_ready;

    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (mem_valid && mem_ready) begin
            pending <= 1'b1;
            {p_write, p_disp, p_length, p_data} <= {mem_write, mem_disp, mem_length, mem_wdata};
        end
        if (mem_done) begin
            pending <= 1'b0;
            if (p_write && !mem_fault && holds(p_disp, size_of(p_length))) cell_ <= piece(p_data, p_disp);
            if (p_write && f_state == 2'd3) wrote <= 1'b1;
        end
        if (accept) begin
            running <= 1'b1;
            wrote   <= 1'b0;
            {r_op, r_length, r_data, r_sp, r_tos} <= {op, length, data, sp, tos_valid};
        end
        if (done) begin
            running <= 1'b0;
            if (!fault && !mem_fail && r_op == 3'd1 && holds(r_sp, room_of(r_length))) begin
                known <= 1'b1;
                value <= r_length == 3'd0 ? {8'h00, r_data[7:0]} : piece(r_data, r_sp);
            end
            if (!fault && !mem_fail && r_op == 3'd0 && place >= sp) known <= 1'b0;
        end
        if ((cancel && cancel_early) || set_sp || change_sp) known <= 1'b0;           // what was popped may be overwritten
        if (set_sp) loaded <= 1'b1;
        if (!rst_n) {pending, known, running, loaded} <= 4'b0000;
    end

    logic [15:0] ip_before = 16'd0;
    logic [16:0] want_next = 17'd0;
    logic        steps;                                // something other than an operation of the stack
    assign steps = len || target || jump || finish || cancel || set_sp || set_ip || change_sp;
    always_comb begin
        assume (rst_n == started);
        assume (!place[0] && !context_length[0]);
        assume (context_length <= 17'd65536 && code_length <= 17'd65536);
        assume (length <= 3'd4 && op <= 3'd4);
        assume (!mem_done || pending);
        assume (!mem_ready || !pending);
        // The unit around it does one thing at a time.
        assume ($countones({len, target, jump, finish, cancel, set_sp, set_ip, change_sp}) <= 1);
        if (steps || op_valid) assume (!running && op_ready);
        if (steps) assume (!op_valid);
        if (op_valid || finish || cancel || change_sp) assume (loaded);
        if (change_sp) assume (!tos_valid);            // the microprogram has emptied the register before
        if (set_sp || change_sp) assume (!set_value[0] && {1'b0, set_value} <= context_length);
        if (mem_done && !mem_fault && !p_write && holds(p_disp, size_of(p_length)) && p_length != 3'd0)
            assume (piece(mem_rdata, p_disp) == cell_);
        if (mem_done && !mem_fault && !p_write && p_length == 3'd0) begin
            assume (mem_rdata[79:8] == 72'd0);
            if (p_disp == place) assume (mem_rdata[7:0] == cell_[7:0]);
        end
        // An instruction changes only what lies above the pops of the same one: see known.

        if (started) begin
            assert (loaded || (!running && !known && !tos_valid && !f_tos_saved[16]));
            if (loaded) assert (!sp[0] && {1'b0, sp} <= context_length);
            if (loaded) assert (!f_sp_saved[0] && {1'b0, f_sp_saved} <= context_length);
            assert (!tos_valid || sp >= 16'd2);
            assert (!f_tos_saved[16] || f_sp_saved >= 16'd2);
            assert (running == (f_state != 2'd0 || done));
            assert (!pending || f_state == 2'd2 || f_state == 2'd3);
            if (f_state != 2'd0) begin
                assert ({f_op, f_length} == {r_op, r_length} && sp == r_sp && r_length <= 3'd4);
                assert (!fault && !mem_fail && (!tos_valid || r_tos));
                if (r_op != 3'd4 && (f_state != 2'd1 || (r_tos && !tos_valid)))      // the length has been checked
                    assert (r_op != 3'd3 && (r_op == 3'd1 ? {1'b0, sp} + room_of(r_length) <= most
                                                          : {1'b0, sp} >= room_of(r_length)));
                if (f_state != 2'd3) assert (!wrote);
            end
            if (f_state == 2'd1 || f_state == 2'd2) if (f_op == 3'd1) assert (result == r_data);
            if (f_state == 2'd2) assert (tos_valid);
            if (f_state == 2'd3) begin
                assert (!tos_valid && r_op != 3'd3 && r_op != 3'd4);
                assert (r_op == 3'd1 ? {1'b0, sp} + room_of(r_length) <= most && r_length > 3'd1
                                     : {1'b0, sp} >= room_of(r_length));
                if (r_op == 3'd1) assert (result == r_data);
            end
            if (mem_valid) begin                       // only inside the stack
                assert (!pending);
                assert ({1'b0, mem_disp} + size_of(mem_length) <= context_length);
                if (mem_write) assert (f_state == 2'd2 ? mem_disp + 16'd2 == sp && mem_length == 3'd1
                                                       : mem_disp == sp && r_op == 3'd1);
                else assert ({1'b0, mem_disp} + room_of(mem_length) == {1'b0, sp});
            end
            if (pending) begin
                assert (p_write == (f_state == 2'd2 || r_op == 3'd1));
                if (f_state == 2'd2) assert (p_disp + 16'd2 == sp && p_length == 3'd1 && p_data[15:0] == tos);
                else begin
                    assert (p_length == r_length);
                    if (r_op == 3'd1) assert (p_disp == sp && p_data == r_data);
                    else assert ({1'b0, p_disp} + room_of(r_length) == {1'b0, sp});
                end
            end
            if (done) begin
                assert (r_length <= 3'd4);
                if (fault) begin                       // too short, or too long: nothing has moved
                    assert (r_op != 3'd4 && !mem_fail && sp == r_sp && tos_valid == r_tos && !wrote);
                    assert (fault_code == (r_op[0] ? 16'h7880 : 16'h3880));
                    assert (r_op[0] ? {1'b0, r_sp} + room_of(r_length) > most
                                    : {1'b0, r_sp} < room_of(r_length));
                end else if (mem_fail) assert (sp == r_sp);
                else begin
                    if (r_op == 3'd0) assert ({1'b0, sp} + room_of(r_length) == {1'b0, r_sp});
                    if (r_op == 3'd1) assert ({1'b0, r_sp} + room_of(r_length) == {1'b0, sp});
                    if (r_op[1] || r_op[2]) assert (sp == r_sp);
                    if (r_op == 3'd4) assert (!tos_valid && !wrote);
                    if (r_op == 3'd3) assert (!wrote);
                    // The stack as a stack
                    if (!r_op[0] && !r_op[2] && known && holds(16'(r_sp - 16'(room_of(r_length))), room_of(r_length))) begin
                        if (r_length == 3'd0) assert (result[7:0] == value[7:0]);
                        else assert (piece(result, 16'(r_sp - 16'(room_of(r_length)))) == value);
                    end
                    if (!r_op[0] && !r_op[2] && r_length == 3'd0) assert (result[79:8] == 72'd0);
                end
                if (!fault && !mem_fail && r_op == 3'd1 && r_length <= 3'd1)
                    assert (tos_valid && tos == (r_length == 3'd0 ? {8'h00, r_data[7:0]} : r_data[15:0]));
                if (!fault && !mem_fail && r_op == 3'd1 && r_length > 3'd1 && holds(r_sp, room_of(r_length)))
                    assert (cell_ == piece(r_data, r_sp));
            end
            if (known) begin
                assert (done || place < sp);
                if (tos_valid && {1'b0, place} + 17'd2 == {1'b0, sp} && !(done && r_op == 3'd1)) assert (tos == value);
                else if (!(done && r_op == 3'd1 && !fault && !mem_fail && holds(r_sp, room_of(r_length))) && !(done && place >= sp))
                    assert (cell_ == value || (tos_valid && {1'b0, place} + 17'd2 == {1'b0, sp}));
            end
        end
    end

    // Instruction pointer and both pointers after each step, against the clock before
    logic        l_len = 0, l_target = 0, l_jump = 0, l_end = 0, l_cancel = 0, l_early = 0, l_set_sp = 0, l_set_ip = 0;
    logic        l_set_flow = 0, l_change = 0;
    logic        l_flow = 0, l_absolute = 0, l_fault = 0, l_jumped = 0, l_tos_valid = 0, l_live = 0;
    logic [15:0] l_code = 0, l_value = 0, l_bits = 0, l_ip = 0, l_sp = 0, l_saved = 0, l_tos = 0;
    logic [16:0] l_tos_saved = 0;
    logic [31:0] l_jump_value = 0;
    logic        seen_len = 1'b0;                      // next has a value
    logic [16:0] next = 17'd0;                         // following instruction, and where a jump goes
    logic [15:0] goal = 16'd0;
    always_ff @(posedge clk) begin
        l_live <= started && rst_n;
        {l_set_flow, l_change} <= {set_flow, change_sp};
        {l_len, l_target, l_jump, l_end, l_cancel, l_early, l_set_sp, l_set_ip} <=
            {len, target, jump, finish, cancel, cancel_early, set_sp, set_ip};
        {l_flow, l_absolute, l_fault, l_jumped, l_code, l_value, l_ip, l_sp, l_saved} <=
            {len_flow, target_absolute, step_fault, jumped, step_code, target ? target_value : set_value, ip, sp, f_sp_saved};
        {l_bits, l_jump_value, l_tos_valid, l_tos, l_tos_saved} <= {len_bits, jump_value, tos_valid, tos, f_tos_saved};
        if (len) next <= {1'b0, ip} + {1'b0, len_bits};
        if (finish && !step_fault) next <= {1'b0, jumped ? goal : next[15:0]};
        if (set_ip) next <= {1'b0, set_value};
        if (set_ip) goal <= set_value;
        if (jump && !step_fault) goal <= jump_value[15:0];
    end
    logic [31:0] from;
    assign from = {16'd0, l_ip} + {{16{l_value[15]}}, l_value};
    always_ff @(posedge clk) if (started && l_live) begin
        if (l_len) assert (l_fault == (({1'b0, l_ip} + {1'b0, l_bits}) > 17'd65535 && !l_flow));
        if (l_len && l_fault) assert (l_code == 16'h0020);
        if (l_target) assert (target_out == (l_absolute ? {16'd0, l_value} : from));
        if (l_jump) begin
            assert (l_fault == (l_jump_value > 32'd65535 || {4'd0, l_jump_value[15:3]} >= code_length));
            if (l_fault) assert (l_code == (l_jump_value > 32'd65535 ? 16'h0020 : 16'h0400));
            assert (jumped == (l_jumped || !l_fault));
        end
        if (l_end) begin
            assert (l_fault == (!l_jumped && l_next > 17'd65535));
            if (l_fault) assert (l_code == 16'h0020 && ip == l_ip && f_sp_saved == l_saved);
            else assert (ip == (l_jumped ? l_goal : l_next[15:0]) && !jumped && f_sp_saved == sp
                         && f_tos_saved == {tos_valid, tos});
        end else if (!l_set_ip) assert (ip == l_ip);
        if (l_set_ip) assert (ip == l_value && jumped == l_set_flow);
        if (l_change) assert (sp == l_value && !tos_valid);
        if (l_cancel) assert (ip == l_ip && !jumped
                              && {sp, tos_valid, tos} == (l_early ? {l_saved, l_tos_saved} : {l_sp, l_tos_valid, l_tos}));
        assert (sp_before == f_sp_saved && tos_valid_before == f_tos_saved[16]);
        if (!l_end && !l_set_sp) assert (f_sp_saved == l_saved && f_tos_saved == l_tos_saved);
    end
    // next and goal are the values of the RTL's own registers.
    logic [16:0] l_next = 0;
    logic [15:0] l_goal = 0;
    always_ff @(posedge clk) {l_next, l_goal} <= {next, goal};
    always_comb if (started && seen_len) assert (f_next == next && following == next[15:0] && (jumped || next_ip == next[15:0]));
    always_comb if (started && jumped) assert (next_ip == goal);
    always_ff @(posedge clk) begin
        if (len || set_ip) seen_len <= 1'b1;
        if (!rst_n) seen_len <= 1'b0;
    end
    always_comb if (finish) assume (seen_len);

    always_ff @(posedge clk) if (started) begin
        cover (done && known && r_op == 3'd0 && r_length == 3'd4 && !fault && !mem_fail && r_tos);
        cover (done && fault && r_op == 3'd0);
        cover (done && mem_fail && tos_valid);
        cover (l_cancel && tos_valid && l_sp != sp);
        cover (l_cancel && tos_valid && sp != f_sp_saved);
        cover (l_end && l_jumped);
        cover (l_end && l_fault);
        cover (done && r_op == 3'd4 && r_tos && !mem_fail);
        cover (l_end && l_jumped && l_live && sp != l_saved);
    end
endmodule
