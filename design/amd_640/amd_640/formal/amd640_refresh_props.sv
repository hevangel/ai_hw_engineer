// The pending-refresh count only falls when a refresh was performed, never
// rises while refresh is disabled, and requests exactly when non-zero.
module amd640_refresh_props (input logic clk);
    (* anyconst *) logic [7:0] interval;
    (* anyseq *)   logic       burst, done;
    logic       rst_n = 1'b0, past = 1'b0;
    logic       req;
    logic [2:0] pending;
    amd640_refresh dut (.clk, .rst_n, .interval, .burst, .done, .req, .pending);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        assume (interval <= 8'd1);           // 16 clocks, or disabled
        if (rst_n) assert (req == (pending != 0));
        if (past) begin
            if (pending < $past(pending)) assert ($past(done) && pending == $past(pending) - 3'd1);
            if (interval == 0) assert (pending == 0);
            if (pending > $past(pending)) assert (interval != 0);
        end
        cover (past && pending == 3);
    end
endmodule
