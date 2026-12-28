// Single-data-phase protocol: FRAME# for one clock, IRDY# only after it, one
// completion pulse per request, all-ones on master abort.
module amd640_pci_initiator_props (input logic clk);
    (* anyseq *) logic        req, pci_gnt_n, devsel_n, trdy_n, stop_n;
    (* anyconst *) logic [1:0] retry_sel;
    (* anyconst *) logic      retry_abort;
    logic        rst_n = 1'b0, past = 1'b0;
    logic        done, backoff, set_mabort, set_tabort, set_retry, pci_req_n;
    logic        frame_n, irdy_n, drive, ad_oe, par_o, par_oe;
    logic [31:0] rdata, ad_o;
    logic [3:0]  cbe_n;
    (* anyseq *) logic cancel;
    amd640_pci_initiator dut (.clk, .rst_n, .cancel, .retry_sel, .retry_abort, .req,
        .cmd(4'h6), .addr(32'h1000), .be(4'hF), .wdata(32'h0), .done, .backoff,
        .rdata, .set_mabort, .set_tabort, .set_retry, .pci_req_n, .pci_gnt_n,
        .frame_n_o(frame_n), .irdy_n_o(irdy_n), .drive, .ad_o, .ad_oe,
        .cbe_n_o(cbe_n), .par_o, .par_oe, .ad_i(32'h12345678),
        .frame_n_i(frame_n), .irdy_n_i(irdy_n), .devsel_n_i(devsel_n),
        .trdy_n_i(trdy_n), .stop_n_i(stop_n));
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n) begin
            assert (frame_n || irdy_n);
            assert (!ad_oe || drive);
            if (set_mabort) assert (rdata == 32'hFFFF_FFFF);
        end
        if (past) begin
            if (!$past(frame_n)) assert (frame_n && !irdy_n);
            if (!frame_n) assert ($past(!pci_gnt_n));
            if ($past(done)) assert (!done);
            // backed off by the retry limit, or cancelled before the bus
            if (backoff && !$past(backoff))
                assert (!retry_sel[0] || $past(cancel));
            if ($past(cancel && !pci_req_n)) assert (done && backoff);
        end
        cover (past && done && rdata == 32'h12345678);
        cover (past && set_mabort);
        cover (past && backoff);
    end
endmodule
