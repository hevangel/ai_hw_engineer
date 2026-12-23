// Properties of the address map: the four BIUs of a module on buses 0 to 3 see the same
// access. Everything is combinational and all inputs are free, so one step covers all
// addresses, lengths, masks and legal bus states.
module intel_43204_access_map_props (
    input logic        clk,
    input logic        other,
    input logic [2:0]  len,
    input logic [1:0]  modifier,
    input logic [23:0] addr,
    input logic [2:0]  mask,
    input logic [7:0]  first, last,
    input logic [15:0] states,             // four bits for each bus
    input logic [3:0]  pick                // any byte of the access
);

    logic [11:0] kind, skip;
    logic [3:0]  answer, low, high, shift;
    logic [95:0] baddr;
    logic [19:0] bbytes, rn;
    logic [23:0] rmod;
    logic [7:0]  rbe;
    genvar b;
    generate for (b = 0; b < 4; b = b + 1) begin : biu
        intel_43204_access_map dut (
            .other_i(other), .length_i(len), .modifier_i(modifier), .addr_i(addr),
            .bus_id_i(b[2:0]), .bus_state_i(states[4*b +: 4]), .disable_i(1'b0), .mask_i(mask),
            .mem_start_i(first), .mem_end_i(last), .kind_o(kind[3*b +: 3]), .answer_o(answer[b]), .low_o(low[b]),
            .high_o(high[b]), .bus_addr_o(baddr[24*b +: 24]), .bus_bytes_o(bbytes[5*b +: 5]),
            .skip_o(skip[3*b +: 3]), .shift_o(shift[b]), .reg_o(rn[5*b +: 5]),
            .reg_module_o(rmod[6*b +: 6]), .reg_be_o(rbe[2*b +: 2]));
    end endgenerate

    // Bus states of a pair, as both buses record them (ic_bus_states.tsv): both up,
    // interchanged, one down; or one in use and the other spare.
    function automatic logic both_used(input logic [3:0] lo, input logic [3:0] hi);
        both_used = {lo, hi} == 8'b0101_0101 || {lo, hi} == 8'b1010_1010
                 || {lo, hi} == 8'b1100_0011 || {lo, hi} == 8'b0011_1100;
    endfunction
    function automatic logic one_used(input logic [3:0] lo, input logic [3:0] hi);
        one_used = {lo, hi} == 8'b0001_0100 || {lo, hi} == 8'b0100_0001
                || {lo, hi} == 8'b1100_0011 || {lo, hi} == 8'b0011_1100;
    endfunction
    logic pair0, pair1, legal;
    assign pair0 = mask[1] ? both_used(states[3:0], states[11:8]) : one_used(states[3:0], states[11:8]);
    assign pair1 = mask[1] ? both_used(states[7:4], states[15:12]) : one_used(states[7:4], states[15:12]);
    // Without interleaving on bit 6, buses 1 and 3 are not part of this memory.
    assign legal = pair0 && (mask[0] ? pair1 : states[7:4] == 0 && states[15:12] == 0);

    // From a memory bus address back to the processor's address (Table B-5).
    function automatic logic [23:0] back(input logic [2:0] m, input logic [23:0] r);
        case (m)
            3'b001:  back = {r[22:6], r[23], r[5:0]};
            3'b010:  back = {r[22:7], r[23], r[6:0]};
            3'b011:  back = {r[21:6], r[23:22], r[5:0]};
            3'b101:  back = {r[21:7], r[23], r[6], r[22], r[5:0]};
            3'b110:  back = {r[21:7], r[23:22], r[6:0]};
            3'b111:  back = {r[20:6], r[23:21], r[5:0]};
            default: back = r;
        endcase
    endfunction

    logic [4:0] bytes;
    always_comb begin
        case (len)
            3'd0: bytes = 5'd1;  3'd1: bytes = 5'd2;  3'd2: bytes = 5'd4;  3'd3: bytes = 5'd6;
            3'd4: bytes = 5'd8;  3'd5: bytes = 5'd10; 3'd6: bytes = 5'd16; default: bytes = 5'd0;
        endcase
    end
    logic [24:0] where_;
    assign where_ = {1'b0, addr} + {21'b0, pick};

    // Which BIU serves the picked byte, and with which bus address.
    logic [3:0] serves, regs, answers, memory;
    logic [23:0] start;                    // 6 bits for each bus
    logic [95:0] there;
    generate for (b = 0; b < 4; b = b + 1) begin : share
        assign start[6*b +: 6]   = {2'b0, skip[3*b +: 3], shift[b]};
        assign memory[b]  = kind[3*b +: 3] == 3'd1;
        assign serves[b]  = memory[b] && {2'b0, pick} >= start[6*b +: 6]
                         && {2'b0, pick} < start[6*b +: 6] + {1'b0, bbytes[5*b +: 5]};
        assign there[24*b +: 24]   = baddr[24*b +: 24] + {20'b0, pick} - {18'b0, start[6*b +: 6]};
        assign regs[b]    = kind[3*b +: 3] > 3'd1;
        assign answers[b] = regs[b] && answer[b];
    end endgenerate

    logic apart, in_range;
    assign apart    = mask[1:0] == 2'b10 && (states[3:0] == 4'b0011 || states[11:8] == 4'b0011)
                   && addr[6:0] + {2'b0, bytes} > 8'd128;
    assign in_range = !where_[24] && where_[23:16] >= first && where_[23:16] <= last;

    integer i;
    always @(posedge clk) begin
        assume ({1'b0, pick} < bytes);
        assume (legal);
        for (i = 0; i < 4; i = i + 1) begin
            // Nothing is lost: the bus address of each byte leads back to its own address.
            if (serves[i]) assert (back(mask, there[24*i +: 24]) == where_[23:0]);
            if (memory[i]) assert (!other && bbytes[5*i +: 5] != 0 && bbytes[5*i +: 5] <= bytes);
            // A part starts at the first byte or ends with the last one.
            if (memory[i]) assert (low[i] ? start[6*i +: 6] == 0
                                          : high[i] && start[6*i +: 6] + {1'b0, bbytes[5*i +: 5]} == {1'b0, bytes});
        end
        // Exactly one bus serves each byte of the memory, and none any other byte.
        assert ((serves & (serves - 4'd1)) == 0);
        // `apart` is the one exception: a request that would lie in two pieces (ledger J27).
        if (!other && in_range && !apart)
            assert (serves != 0);
        if (!in_range) assert (serves == 0);
        // At most one BIU answers for a register, and never together with memory.
        assert ((answers & (answers - 4'd1)) == 0);
        assert (regs == 0 || (other && memory == 0));
        // A BIU is quiet only for the IPC register, and then its partner answers if it can.
        assert ((memory & ~answer) == 0);
        // With bus 0 as the spare of bus 2 nobody can answer (p.9-3).
        if (regs != answers) assert ((regs == 4'b0101 || (regs == 4'b0100 && answers == 0))
                                         && kind[8:6] == 3'd4 && rn[14:10] == 5'h0C);

        cover (serves == 4'b0001 && memory == 4'b0011);
        cover (serves == 4'b1000 && memory == 4'b1100 && shift[3]);
        cover (serves != 0 && apart == 0 && mask == 3'b110 && low[0] && high[0] && addr[5:0] == 6'd63 && len == 3'd6);
        cover (apart && serves == 0 && in_range);
        cover (answers == 4'b0100 && regs == 4'b0101);
        cover (answers == 4'b0001 && regs == 4'b0001 && kind[2:0] == 3'd4);
    end

endmodule
