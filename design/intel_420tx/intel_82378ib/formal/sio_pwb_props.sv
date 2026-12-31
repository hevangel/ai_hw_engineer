// The posted write buffer's ISA handshake, for any loads and acknowledges.
// The exactly-once property of each byte is in sio_pwb itself.
module sio_pwb_props (input logic clk);
    (* anyseq *) logic        load, load_bios, isa_ack;
    (* anyseq *) logic [23:2] load_addr;
    (* anyseq *) logic [3:0]  load_be;
    (* anyseq *) logic [31:0] load_data;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        full, isa_req, isa_word, isa_bios;
    logic [23:0] isa_addr;
    logic [15:0] isa_wdata;

    sio_pwb dut (.*);

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n) assume (!(load && full));      // the target retries
        if (rst_n) begin
            assert (!(isa_req && isa_word && isa_addr[0]));
            if (isa_req) assert (full);
        end
        if (past && $past(isa_req && !isa_ack))
            assert (isa_req && $stable({isa_addr, isa_wdata, isa_word}));
        cover (past && isa_req && isa_ack && isa_word);
        cover (past && !full && $past(full));
    end
endmodule
