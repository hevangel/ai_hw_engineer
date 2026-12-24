// Properties of the bus state block for any state, configuration and one event.
module intel_43205_bus_switch_props (
    input logic       clk,
    input logic [3:0] state,
    input logic       four_way, redundant, spare,
    input logic [2:0] event_no             // 0 to 4: one event; else none
);

    // The seven states of Figures 6-1 and 6-2 (BEB BEN EB EN).
    function automatic logic legal(input logic [3:0] s);
        legal = s == 4'b0000 || s == 4'b0001 || s == 4'b0100 || s == 4'b0101
             || s == 4'b1010 || s == 4'b1100 || s == 4'b0011;
    endfunction

    logic [3:0] next, again;
    intel_43205_bus_switch dut (
        .state_i(state), .four_way_i(four_way), .redundant_i(redundant), .spare_i(spare),
        .up_normal_i(event_no == 3'd0), .up_backup_i(event_no == 3'd1),
        .down_normal_i(event_no == 3'd2), .down_backup_i(event_no == 3'd3),
        .interchange_i(event_no == 3'd4), .state_o(next));
    intel_43205_bus_switch dut2 (
        .state_i(next), .four_way_i(four_way), .redundant_i(redundant), .spare_i(spare),
        .up_normal_i(1'b0), .up_backup_i(1'b0), .down_normal_i(1'b0), .down_backup_i(1'b0),
        .interchange_i(1'b1), .state_o(again));

    always @(posedge clk) begin
        assume (legal(state));
        // Without a partner bus only the normal one can be attached.
        if (!four_way && !redundant) assume (state[3:1] == 3'b000);
        assert (legal(next));
        if (event_no > 3'd4) assert (next == state);
        // A second Interchange undoes the first.
        if (event_no == 3'd4) assert (again == state);
        // Without a partner bus nothing brings the back-up bus in.
        if (!four_way && !redundant && state == 4'b0000) assert (next[3:1] == 3'b000);
        // Losing the last bus leaves the node detached.
        if (state == 4'b1100 && event_no == 3'd3) assert (next == 4'b0000);
        if (state == 4'b0011 && event_no == 3'd2) assert (next == 4'b0000);

        cover (state == 4'b0101 && next == 4'b1010);
        cover (state == 4'b0101 && next == 4'b1100);
        cover (state == 4'b0001 && next == 4'b0100);
        cover (state == 4'b1100 && next == 4'b0101);
    end

endmodule
