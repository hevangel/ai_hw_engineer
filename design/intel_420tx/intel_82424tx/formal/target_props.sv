// Free pins for the PCI target's FORMAL invariants.
module target_props (input logic clk);
    (* anyseq *) logic        post_en;
    (* anyseq *) logic        enable, own_cycle, memcs_n, frame_n_i, irdy_n_i,
                              dec_to_dram, dram_done, snoop_done;
    (* anyseq *) logic [31:0] ad_i;
    logic        pstb_n, pw_r_n;
    (* anyseq *) logic [3:0]  cbe_n_i;
    (* anyseq *) logic [2:0]  dec_row;

    logic        rst_n = 1'b0;
    logic        devsel_n_o, trdy_n_o, stop_n_o, tgt_oe, ad_oe, dec_we,
                 dram_req, dram_we, snoop_req;
    logic [31:0] dec_addr;
    logic [31:2] dram_addr;
    logic [2:0]  dram_row;
    logic [3:0]  dram_be;
    logic [31:4] snoop_addr;

    logic        unwritten, unsnooped;

    cdc_target dut (.*);

    always @(posedge clk) rst_n <= 1'b1;
endmodule
