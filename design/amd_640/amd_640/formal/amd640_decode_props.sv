// Decode invariants for every register setting and address.
module amd640_decode_props (input logic clk);
    (* anyseq *) logic [1023:0] cfg;
    (* anyseq *) logic [31:0]   addr;
    (* anyseq *) logic          we, smiact_n;
    logic        to_dram, cacheable, wp;
    logic [29:0] dram_addr;
    logic [2:0]  bank;
    amd640_decode dut (.cfg, .addr, .we, .smiact_n, .to_dram, .dram_addr, .bank,
        .cacheable, .write_protect(wp));
    logic smm;
    assign smm = !smiact_n || cfg[8*'h6D + 4];
    always @(posedge clk) begin
        if (to_dram) assert (addr[31:30] == 0 && bank <= 5);
        if (to_dram) assert (dram_addr[29:22] < cfg[8*'h5A + 8*bank +: 8]);
        // Only the SMM redirection moves an address.
        if (dram_addr != addr[29:0])
            assert (smm && cfg[8*'h63 + 1] && addr[31:17] != 0 && addr[31:19] == 0);
        // VGA window stays on PCI unless 63h bit 0 is set.
        if (addr[31:17] == 15'h0005 && !cfg[8*'h63]) assert (!to_dram);
        // A shadow segment with no enable bits stays on PCI.
        if (addr[31:16] == 16'h000F && cfg[8*'h63 + 4 +: 2] == 0) assert (!to_dram);
        if (addr[31:16] == 16'h000F && we && !cfg[8*'h63 + 4]) assert (!to_dram);
        if (cacheable) assert (addr[31:30] == 0);
        if (wp) assert (addr[31:18] == 14'h0003);
        cover (to_dram && bank == 5);
        cover (to_dram && dram_addr != addr[29:0]);
    end
endmodule
