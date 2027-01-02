// Line buffer handshakes on both sides, for any clients, memory and flush
// events.
module sio_lbuf_props (input logic clk);
    (* anyseq *) logic        wide, release_bus, invalidate, req, we, p_done;
    (* anyseq *) logic [31:2] addr;
    (* anyseq *) logic [3:0]  be;
    (* anyseq *) logic [31:0] wdata, p_rdata;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        pending, flushing, done, p_req, p_we;
    logic [31:0] rdata, p_addr, p_wdata;
    logic [3:0]  p_be;

    sio_lbuf dut (.*);

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // a client asks for a byte or word and holds it until done
        if (rst_n) assume (!req || be != 4'h0);
        if (past && $past(req) && !done)
            assume (req && $stable({we, addr, be, wdata}));
        if (p_done) assume (past && $past(p_req));
        if (past) assume ($stable(wide));
        if (rst_n) begin
            if (p_req) assert (pending);
            if (p_req) assert (p_addr[1:0] == 2'b00);
            if (p_req && p_we) assert (flushing && p_be != 4'h0);
            if (done) assert (past && $past(req));
        end
        if (past) begin
            // a PCI cycle is held unchanged until it completes
            if ($past(p_req) && !p_done)
                assert (p_req && $stable({p_we, p_addr}));
            if ($past(p_req && p_we) && !p_done)
                assert ($stable({p_be, p_wdata}));
        end
        cover (past && done && !we);
        cover (past && done && we && wide);
        cover (past && p_req && p_we && p_be == 4'hF);
        cover (past && p_done && !p_we);
    end
endmodule
