// Arbiter invariants for any configuration and request pattern.
module sio_arbiter_props (input logic clk);
    (* anyseq *) logic [7:0] papc;
    (* anyseq *) logic       park, frame, irdy;
    (* anyseq *) logic [3:0] req;
    logic       rst_n = 1'b0, past = 1'b0, older = 1'b0, oldest = 1'b0;
    logic [3:0] gnt;
    sio_arbiter dut (.clk, .rst_n, .papc, .park, .req, .frame, .irdy, .gnt);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        older <= past;
        oldest <= older;
        if (rst_n) assert ($onehot0(gnt));
        if (past) begin
            // a new grant goes to a requester, or parks on the CPU
            if (gnt != 4'h0 && gnt != $past(gnt))
                assert ((gnt & $past(req)) != 4'h0
                        || (gnt == 4'b0100 && $past(park && req == 4'h0)));
            // never moved on an idle bus without a clock between
            if (gnt != 4'h0 && $past(gnt) != 4'h0 && gnt != $past(gnt))
                assert ($past(frame || irdy));
            // a lone requester is served within two clocks
            if (older && oldest && req == $past(req) && req == $past(req, 2)
                    && $onehot(req))
                assert (gnt == req);
        end
        cover (past && gnt == 4'b0001);
        cover (past && gnt == 4'b0010);
        cover (past && gnt == 4'b0100);
        cover (past && gnt == 4'b1000);
    end
endmodule
