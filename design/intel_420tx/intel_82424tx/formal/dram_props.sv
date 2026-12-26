// Free pins for the DRAM controller's FORMAL invariants. The request side holds
// a request unchanged until done.
module dram_props (input logic clk);
    (* anyseq *) logic        req, we, code, page_write, page_code, page_read,
                              refresh_off, cas_wait, mhz33;
    (* anyseq *) logic [31:2] addr;
    (* anyseq *) logic [2:0]  row;
    (* anyseq *) logic [3:0]  be;
    (* anyseq *) logic [31:0] wdata, md_i;

    logic        rst_n = 1'b0;
    logic        done, we_n, md_oe;
    logic [31:0] rdata, md_o;
    logic [4:0]  ras_n;
    logic [7:0]  cas_n;
    logic [10:0] ma;

    // A short refresh interval, so that the proofs see refreshes collide with
    // accesses.
    cdc_dram #(.Refresh33(10'd24), .Refresh25(10'd20)) dut (.*);

    logic past = 1'b0;
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (past && $past(req && !done))
            assume (req && $stable({we, code, addr, row, be, wdata}));
        if (req) assume (row <= 3'd4 && (!we || be != 4'h0));
    end
endmodule
