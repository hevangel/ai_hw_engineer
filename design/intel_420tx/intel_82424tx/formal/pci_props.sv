// Free pins for the PCI master's FORMAL invariants. The request side keeps its
// promise to hold a request unchanged until done.
module pci_props (input logic clk);
    (* anyseq *) logic        more;
    (* anyseq *) logic [3:0]  mlt;
    logic        accept;
    (* anyseq *) logic        req, gnt_n, frame_n_i, irdy_n_i, devsel_n_i,
                              trdy_n_i, stop_n_i;
    (* anyseq *) logic [3:0]  cmd, be;
    (* anyseq *) logic [31:0] addr;
    (* anyseq *) logic        pcidp;
    logic        pstb_n, pw_r_n;

    logic        rst_n = 1'b0;
    logic        done, mabort, tabort, req_n, frame_n_o, irdy_n_o, frame_oe,
                 irdy_oe, ad_oe, cbe_oe, par_o, par_oe;
    logic [31:0] ad_o;
    logic [3:0]  cbe_n_o;

    cdc_pci dut (.*);

    logic past = 1'b0;
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // A request is held until done; its data changes only after a transfer.
        if (past && $past(req && !done)) assume (req && $stable(cmd));
        if (past && $past(req && !done && !accept))
            assume ($stable({be, addr}));
    end
endmodule
