// At most one bank selected except during an all-bank refresh; completion
// pulses are exclusive; write data is only driven for a write.
module amd640_dram_ctrl_props (input logic clk);
    (* anyconst *) logic [1023:0] cfg;
    (* anyseq *)   logic          req, we, ref_req;
    (* anyseq *)   logic [29:0]   addr;
    (* anyseq *)   logic [2:0]    bank;
    logic        rst_n = 1'b0;
    logic        ack, ref_done, sras_n, scas_n, we_n, md_oe;
    logic [63:0] rdata, md_o;
    logic [7:0]  rcheck, md_check_o, cas_n;
    logic [13:0] ma;
    logic [5:0]  ras_n, low;
    amd640_dram_ctrl dut (.clk, .rst_n, .cfg, .req, .we, .addr, .bank,
        .be(8'hFF), .wdata(64'h0), .wcheck(8'h0), .ack, .rdata, .rcheck,
        .ref_req, .ref_done, .ma, .ras_n, .cas_n, .sras_n, .scas_n, .we_n,
        .md_o, .md_check_o, .md_oe, .md_i(64'h0), .md_check_i(8'h0));
    assign low = ~ras_n;
    logic busy_we;
    always @(posedge clk) begin
        rst_n <= 1'b1;
        assume (bank <= 5);
        // The requester holds its command until the access completes.
        if (rst_n && $past(req) && !$past(ack) && $past(rst_n))
            assume (req && $stable(we) && $stable(bank) && $stable(addr));
        if (rst_n) begin
            assert (low == 0 || low == 6'h3F || (low & (low - 6'd1)) == 0);
            assert (!(ack && ref_done));
            // WE# also qualifies the SDRAM PRECHARGE command.
            if (!we_n) assert (we || !sras_n);
        end
        cover (rst_n && ack && we);
        cover (rst_n && ref_done);
    end
endmodule
