// PCI arbiter: REQ1#-REQ4#, PREQ# (AMD-645) and the processor.
// 75h bit 7 selects fixed or rotating priority, 75h bits 3-0 the initiator
// bus timeout (units of 32 PCI clocks), 76h bits 7 and 5-4 give the processor
// a turn after every one, two or three initiator grants.
`default_nettype none
module amd640_arbiter (
    input  wire logic       clk,
    input  wire logic       rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0] r75,
    input  wire logic [7:0] r76,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic [5:0] req,     // 0-3 REQ1-4#, 4 PREQ#, 5 processor
    input  wire logic       bus_idle,
    output logic [5:0]      gnt
);
    logic [2:0] owner, last, pick;
    logic [2:0] cand [1:6];          // candidates in rotating order
    for (genvar k = 1; k <= 6; k++) begin : g_cand
        logic [3:0] s;
        assign s = {1'b0, last} + 4'(k);
        assign cand[k] = 3'((s >= 4'd6) ? s - 4'd6 : s);
    end
    logic       owned, pick_valid;
    logic [1:0] since_cpu;
    logic [8:0] idle_cnt;
    logic       cpu_turn, timeout;

    assign cpu_turn = r76[7] && r76[5:4] != 2'b00 && req[5]
                      && since_cpu >= r76[5:4];
    assign timeout  = r75[3:0] != 4'd0 && bus_idle
                      && idle_cnt >= {r75[3:0], 5'd0} - 9'd1;

    always_comb begin
        pick = 3'd5;
        pick_valid = 1'b0;
        if (r75[7]) begin                         // rotate from the last owner
            for (int k = 6; k >= 1; k--)
                if (req[cand[k]]) begin pick = cand[k]; pick_valid = 1'b1; end
        end else begin
            for (int c = 5; c >= 0; c--)
                if (req[c]) begin pick = 3'(c); pick_valid = 1'b1; end
        end
        if (cpu_turn) begin pick = 3'd5; pick_valid = 1'b1; end
    end

    // Parked on the processor when nothing is requesting.
    always_comb begin
        gnt = 6'h0;
        if (owned) gnt[owner] = 1'b1;
        else gnt[5] = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            owned <= 1'b0; owner <= 3'd5; last <= 3'd5;
            since_cpu <= 2'd0; idle_cnt <= 9'd0;
        end else begin
            idle_cnt <= (owned && bus_idle) ? idle_cnt + 9'd1 : 9'd0;
            if (!owned) begin
                if (pick_valid) begin
                    owned <= 1'b1;
                    owner <= pick;
                    last  <= pick;
                    if (pick == 3'd5) since_cpu <= 2'd0;
                    else if (since_cpu != 2'd3) since_cpu <= since_cpu + 2'd1;
                end
            end else if (bus_idle && (!req[owner] || timeout))
                owned <= 1'b0;                    // one turnaround cycle
        end
    end
endmodule
`default_nettype wire
