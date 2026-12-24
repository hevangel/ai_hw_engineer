// Two nodes on one duplicated report line start in the same clock. Both must
// receive the higher report, with a good, stuck or (for equal reports) dying second copy.
module intel_43205_report_line_props (
    input logic clk
);

    (* anyconst *) logic [13:0] msg_a;     // sequence, type, bus ID, module ID
    (* anyconst *) logic [13:0] msg_b;
    (* anyconst *) logic [1:0]  copy;      // second copy: 0 good, 1 stuck at 0, 2 at 1, 3 dies

    logic [5:0] cycle = 6'd0;
    logic       init, send, a_out, b_out, both;
    logic [1:0] line;
    always_ff @(posedge clk) if (cycle != 6'd63) cycle <= cycle + 6'd1;
    assign init = cycle < 6'd2;
    assign send = cycle == 6'd5;
    assign both = a_out || b_out;
    always_comb begin
        line[0] = both;
        unique case (copy)
            2'd0: line[1] = both;
            2'd1: line[1] = 1'b0;
            2'd2: line[1] = 1'b1;
            2'd3: line[1] = cycle < 6'd12 && both;
        endcase
    end

    logic a_can, b_can, a_start, b_start, a_done, b_done, a_bad, b_bad;
    logic [13:0] a_got, b_got;
    intel_43205_report_line a (
        .clk(clk), .init_i(init), .line_i(line), .line_o(a_out),
        .send_i(send), .seq_i(msg_a[13]), .type_i(msg_a[12:9]), .bus_i(msg_a[8:6]),
        .module_i(msg_a[5:0]), .can_send_o(a_can), .start_o(a_start), .done_o(a_done),
        .bad_o(a_bad), .seq_o(a_got[13]), .type_o(a_got[12:9]), .bus_o(a_got[8:6]),
        .module_o(a_got[5:0]));
    intel_43205_report_line b (
        .clk(clk), .init_i(init), .line_i(line), .line_o(b_out),
        .send_i(send), .seq_i(msg_b[13]), .type_i(msg_b[12:9]), .bus_i(msg_b[8:6]),
        .module_i(msg_b[5:0]), .can_send_o(b_can), .start_o(b_start), .done_o(b_done),
        .bad_o(b_bad), .seq_o(b_got[13]), .type_o(b_got[12:9]), .bus_o(b_got[8:6]),
        .module_o(b_got[5:0]));

    logic [13:0] higher;
    assign higher = msg_a > msg_b ? msg_a : msg_b;

    always @(posedge clk) begin
        // A copy that dies while two different reports compete is not covered (K53).
        if (copy == 2'd3) assume (msg_a == msg_b);
        if (cycle == 6'd5) assert (a_can && b_can);
        // 17 bits: the first in clock 6, parity in clock 22.
        assert (a_done == (cycle == 6'd22) && b_done == (cycle == 6'd22));
        assert (a_start == (cycle == 6'd7) && b_start == (cycle == 6'd7));
        assert (!a_bad && !b_bad);
        if (cycle == 6'd22) assert (a_got == higher && b_got == higher);
        if (cycle > 6'd22) assert (!a_out && !b_out);

        cover (cycle == 6'd22 && a_done && msg_a < msg_b && copy == 2'd2);
        cover (cycle == 6'd22 && a_done && msg_a == msg_b && copy == 2'd3);
    end

endmodule
