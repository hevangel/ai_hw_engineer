// Free inputs and reset for the core's FORMAL invariants, plus the rules that
// show at its ports.
module cdc_props (input logic clk);
    (* anyseq *) logic        io_req, io_we, mem_we, mem_code, smiact,
                              ev_target_abort, ev_master_abort,
                              ev_shutdown;
    (* anyseq *) logic [15:0] io_addr;
    (* anyseq *) logic [7:0]  io_wdata;
    (* anyseq *) logic [31:0] mem_addr;

    logic        rst_n = 1'b0;
    logic        io_claim, cfg_fwd, cpurst_req, init_req, deturbo,
                 mem_to_dram, mem_cacheable, pci_mem_access_en;
    logic [7:0]  io_rdata;
    logic [5:0]  dram_mode;
    logic [31:0] cfg_ad;
    logic [2:0]  mem_row;

    (* anyseq *) logic        pci_we;
    (* anyseq *) logic [31:0] pci_addr;
    logic        pci_to_dram;
    logic [2:0]  pci_row;

    (* anyseq *) logic [31:0] v_addr;
    logic        v_ok;
    logic [2:0]  v_row;
    logic [7:0]  scc;

    logic [7:0]  hbc, pbc;
    logic [3:0]  mlt;

    intel_82424tx_core dut (.*);

    always @(posedge clk) rst_n <= 1'b1;

    always @* if (rst_n) begin
        // A cycle is answered here or forwarded, never both
        assert (!(io_claim && cfg_fwd));
        if (cfg_fwd) assert (io_addr[15:12] == 4'hC && io_addr[11:8] != 4'h0);
        assert (!(cpurst_req && init_req));
    end
endmodule
