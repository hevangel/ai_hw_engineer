// Exactly one grant; a grant goes only to a requester; without a bus timeout
// it is held while that requester keeps asking.
module amd640_arbiter_props (input logic clk);
    (* anyseq *) logic [7:0] r75, r76;
    (* anyseq *) logic [5:0] req;
    (* anyseq *) logic       bus_idle;
    logic       rst_n = 1'b0, past = 1'b0;
    logic [5:0] gnt;
    amd640_arbiter dut (.clk, .rst_n, .r75, .r76, .req, .bus_idle, .gnt);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n) assert (gnt != 0 && (gnt & (gnt - 6'd1)) == 0);
        if (rst_n && past)
            for (int i = 0; i < 5; i++) begin
                if (gnt[i] && !$past(gnt[i])) assert ($past(req[i]));
                if ($past(gnt[i]) && $past(req[i]) && $past(r75[3:0]) == 0)
                    assert (gnt[i]);
            end
        cover (past && gnt[0]);
        cover (past && gnt[4] && $past(gnt[4]));
    end
endmodule
