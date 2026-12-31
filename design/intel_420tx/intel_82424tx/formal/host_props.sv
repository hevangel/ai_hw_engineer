// Free pins and reset for the bus interface's FORMAL invariants.
module host_props (input logic clk);
    (* anyseq *) logic        ads_n, m_io_n, d_c_n, w_r_n, blast_n, smiact_n,
                              dram_done, pci_done, pci_mabort, pci_tabort;
    (* anyseq *) logic [31:2] a;
    (* anyseq *) logic [3:0]  be_n;
    (* anyseq *) logic [31:0] d_i;
    (* anyseq *) logic        hit_hold, wb_busy, wb_pci;
    logic        boff_n, backed_off;
    logic        hd_take, hd_mem;

    logic        rst_n = 1'b0;
    logic        brdy_n, ken_n, cpurst_req, init_req, deturbo, dram_req,
                 dram_we, pci_req, pci_mem_access_en;
    logic [31:0] d_o, pci_ad;
    logic [31:2] dram_addr;
    logic [2:0]  dram_row;
    logic [3:0]  dram_be, pci_cmd, pci_be;
    logic        dram_code;
    logic [5:0]  dram_mode;

    (* anyseq *) logic        snoop_req, pci_dec_we;
    (* anyseq *) logic [31:4] snoop_addr;
    (* anyseq *) logic [31:0] pci_dec_addr;
    logic        pci_to_dram, snoop_done, ahold, eads_n, a_oe;
    logic [2:0]  pci_row;
    logic [31:4] a_o;

    (* anyseq *) logic        flush_done;
    (* anyseq *) logic [31:0] v_addr;
    logic        dram_alloc, flush_req, v_ok;
    logic [7:0]  scc;
    logic [2:0]  v_row;

    (* anyseq *) logic        ev_post_mabort, ev_post_tabort;
    logic [7:0]  hbc, pbc;
    logic [3:0]  mlt;

    cdc_bridge dut (.*);

    always @(posedge clk) rst_n <= 1'b1;
endmodule
