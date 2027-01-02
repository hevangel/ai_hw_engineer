// Arbiter invariants for any configuration and bus activity.
module sio_arbiter_props (input logic clk);
    (* anyseq *) logic [7:0] papc;
    (* anyseq *) logic       park, bus_lock, frame, irdy, trdy, stop, devsel,
                             lock, sio_retry, sio_blocked, gat_hold;
    (* anyseq *) logic [1:0] mrt;
    (* anyseq *) logic [3:0] req;
    logic       rst_n = 1'b0, past = 1'b0;
    logic [3:0] gnt;
    logic       resume;
    sio_arbiter dut (.*);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n) assert ($onehot0(gnt));
        if (past) begin
            // RESUME# follows a passed condition, for one clock
            if (resume) assert (!$past(sio_blocked));
            if ($past(resume)) assert (!resume);
            // the grant held for guaranteed access time does not move
            if ($past(gat_hold && gnt == 4'b0001)) assert (gnt == 4'b0001);
        end
        cover (past && gnt == 4'b0001);
        cover (past && gnt == 4'b0010);
        cover (past && gnt == 4'b0100);
        cover (past && gnt == 4'b1000);
        cover (past && resume);
        cover (past && gnt == 4'b0010 && req[2]);
    end
endmodule
