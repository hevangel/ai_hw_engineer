// DRAM refresh interval timer: registers 6Ah (interval in units of 16 HCLK,
// 0 disables) and 6Bh bit 6 (burst: four rows every four intervals).
`default_nettype none
module amd640_refresh (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic [7:0] interval,
    input  wire logic       burst,
    input  wire logic       done,       // one refresh performed
    output logic            req,
    output logic [2:0]      pending
);
    logic [11:0] cnt;
    logic        tick;
    logic [1:0]  group;
    logic [3:0]  add;
    logic [3:0]  sum;

    assign tick = (interval != 8'h0) && (cnt >= {interval, 4'h0} - 12'd1);
    assign add  = !tick ? 4'd0 : (!burst ? 4'd1 : (group == 2'd3 ? 4'd4 : 4'd0));
    assign sum  = {1'b0, pending} + add - {3'b0, done && pending != 3'd0};
    assign req  = pending != 3'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt     <= 12'd0;
            group   <= 2'd0;
            pending <= 3'd0;
        end else begin
            cnt <= (interval == 8'h0 || tick) ? 12'd0 : cnt + 12'd1;
            if (tick) group <= group + 2'd1;
            pending <= (sum > 4'd7) ? 3'd7 : sum[2:0];   // saturate
        end
    end
endmodule
`default_nettype wire
