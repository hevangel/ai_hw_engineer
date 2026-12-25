// Initiator-side PCI rules of sio_pci_master, for any target.
module sio_pci_master_props (input logic clk);
    (* anyseq *) logic        req, we, bus_gnt, frame_n_i, irdy_n_i,
                              devsel_n_i, trdy_n_i, stop_n_i;
    (* anyseq *) logic [31:0] addr, wdata, ad_i;
    (* anyseq *) logic [3:0]  be;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        done, set_mabort, set_rtabort, bus_req, active;
    logic        frame_n_o, irdy_n_o, ad_oe;
    logic [31:0] rdata, ad_o;
    logic [3:0]  cbe_n_o;

    sio_pci_master dut (.*);

    logic [3:0] waited = 4'd0;
    logic       retried = 1'b0;
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n && !irdy_n_o && !stop_n_i && !devsel_n_i && trdy_n_i)
            retried <= 1'b1;
        waited <= (!irdy_n_o && devsel_n_i) ? waited + 4'd1 : 4'd0;
        // a compliant target keeps DEVSEL# until the cycle ends, unless it
        // aborts with STOP#
        if (past && $past(!irdy_n_o && !devsel_n_i && stop_n_i) && !irdy_n_o
                && stop_n_i)
            assume (!devsel_n_i);
        if (rst_n) begin
            assert (frame_n_o || irdy_n_o);          // one data phase
            if (ad_oe) assert (active);
            if (!irdy_n_o && !we) assert (!ad_oe);   // turnaround on reads
            assert (waited <= 4'd5);                 // master abort
        end
        if (past) begin
            if ($past(!frame_n_o)) assert (!irdy_n_o);
            // a transaction starts only when granted and idle
            if (!frame_n_o) assert ($past(bus_gnt && frame_n_i && irdy_n_i));
            if ($past(!frame_n_o)) assert (frame_n_o);
        end
        cover (past && done && !set_mabort);
        cover (past && set_mabort);
        cover (past && set_rtabort);
        cover (retried && done && !set_mabort && !set_rtabort);
    end
endmodule
