// Bookkeeping of the decoder: the bits taken from the stream are exactly the bits counted
// in the instruction, so the next one starts right behind. A finished instruction is held.
module intel_43201_decoder_props (
    input logic        clk,
    input logic        rst_n,
    input logic        restart,
    input logic [15:0] ip,
    input logic [31:0] window,
    input logic [6:0]  avail,
    input logic        at_end,
    input logic        bus_error,
    input logic        ready
);
    logic [4:0]       take;
    logic             valid, undefined, fetch_fault, fetch_error, branch, absolute;
    logic [15:0]      ip_out, target;
    logic [8:0]       length;
    logic [7:0]       number;
    logic [8:0]  size, opnd;
    logic [5:0]  mode, sel_mode, base_kind, index_kind;
    logic [23:0]  sel_as, base_as, index_as;
    logic [47:0] sel_disp, direct, base_disp, index_disp;

    logic [3:0] state;
    logic [1:0] ref_no, refs;

    intel_43201_decoder dut (
        .f_state_o(state), .f_ref_o(ref_no), .f_refs_o(refs),
        .clk(clk), .rst_n(rst_n), .restart_i(restart), .ip_i(ip), .window_i(window), .avail_i(avail),
        .end_i(at_end), .bus_error_i(bus_error), .take_o(take), .valid_o(valid), .ready_i(ready),
        .ip_o(ip_out), .length_o(length), .undefined_o(undefined), .fetch_fault_o(fetch_fault),
        .fetch_error_o(fetch_error), .operator_o(number), .size_o(size), .opnd_o(opnd),
        .branch_o(branch), .absolute_o(absolute), .target_o(target), .mode_o(mode),
        .sel_mode_o(sel_mode), .sel_as_o(sel_as), .sel_disp_o(sel_disp), .direct_o(direct),
        .base_kind_o(base_kind), .base_as_o(base_as), .base_disp_o(base_disp),
        .index_kind_o(index_kind), .index_as_o(index_as), .index_disp_o(index_disp));

    logic [331:0] record, record_before = 332'd0;
    logic         started = 1'b0, held = 1'b0, begun = 1'b0;
    logic [15:0]  position = 16'd0;        // of the next bit in the stream
    logic [15:0]  ip_before = 16'd0;

    assign record = {number, size, opnd, branch, absolute, target, mode, sel_mode, sel_as, sel_disp,
                     direct, base_kind, base_as, base_disp, index_kind, index_as, index_disp};

    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (!rst_n) begin
            position <= 16'd0;
            begun    <= 1'b0;
        end else begin
            position <= restart ? ip : position + {11'd0, take};
            begun    <= 1'b1;
        end
        held          <= rst_n && valid && !ready && !restart;
        record_before <= record;
        ip_before     <= ip_out;
    end

    // Rough bounds that keep the 9-bit length from overflowing; the longest instruction has
    // 272 bits, which the simulation reaches.
    logic [8:0] at_ref;
    assign at_ref = 9'd10 + 9'd103 * {7'd0, ref_no};

    always_comb begin
        assume (rst_n == started);
        if (started) begin
            assert (position == ip_out + {7'd0, length});
            assert ({2'b00, take} <= avail);
            if (valid) assert (take == 5'd0);
            if (held) assert (valid && record == record_before && ip_out == ip_before);
            assert (!(undefined && (fetch_fault || fetch_error)) && !(fetch_fault && fetch_error));
            if (undefined || fetch_fault || fetch_error) assert (valid);

            // Needed for the induction
            assert (state <= 4'd9);
            if (state >= 4'd2 && state <= 4'd6) assert (ref_no < refs);
            if (state < 4'd2) assert (ref_no == 2'd0);
            unique case (state)
                4'd0:    assert (length == 9'd0);
                4'd1:    assert (length <= 9'd6);
                4'd2:    assert (length <= at_ref);
                4'd3:    assert (length <= at_ref + 9'd5);
                4'd4:    assert (length <= at_ref + 9'd31);
                4'd5:    assert (length <= at_ref + 9'd47);
                4'd6:    assert (length <= at_ref + 9'd75);
                4'd7:    assert (length <= 9'd319);
                4'd8:    assert (length <= 9'd336);
                default: assert (length <= 9'd341);
            endcase
        end
    end

    always_ff @(posedge clk) begin
        cover (started && valid && !undefined && !fetch_fault && !fetch_error && length > 9'd100);
        cover (started && valid && undefined);
        cover (started && valid && fetch_fault && length != 9'd0);
        cover (started && valid && fetch_error);
        cover (started && valid && branch && absolute);
        cover (started && valid && ready && ip_out != 16'd0 && begun);
    end
endmodule
