// Target-side PCI protocol and the expansion bus handshake, for any inputs.
module sio_pci_target_props (input logic clk);
    (* anyseq *) logic        idsel, frame_n_i, irdy_n_i, devsel_n_i;
    (* anyseq *) logic [31:0] ad_i, cfg_rdata;
    (* anyseq *) logic [3:0]  cbe_n_i;
    (* anyseq *) logic [7:0]  pcicon, at_rdata, inta_vector, isa_rdata;
    (* anyseq *) logic        bios_hit, bios_positive, at_claim, at_to_isa,
                              at_local_rd, cs_bios_timer, cs_sg, inta_done,
                              isa_ack;
    (* anyseq *) logic [15:0] timer_count;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        devsel_n_o, trdy_n_o, stop_n_o, ad_oe, set_stabort, cfg_we;
    logic        mem_cycle, is_write, at_strobe, inta_start;
    logic        isa_req, isa_we, isa_mem, isa_bios;
    logic [31:0] ad_o, cfg_wdata, mem_addr;
    logic [7:2]  cfg_addr;
    logic [3:0]  cfg_be;
    logic [15:0] io_addr, timer_wdata;
    logic [7:0]  byte_wdata, isa_wdata;
    logic [1:0]  timer_we;
    logic [23:0] isa_addr;

    sio_pci_target dut (.*);

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // the decoders are combinational: stable while the address is
        if (past && $stable(io_addr) && $stable(is_write))
            assume ($stable({at_claim, at_to_isa, at_local_rd, cs_bios_timer,
                             cs_sg}));
        if (rst_n) begin
            assert (trdy_n_o || !devsel_n_o);          // TRDY# needs DEVSEL#
            if (ad_oe) assert (!trdy_n_o && !is_write);
            if (cfg_we) assert (!irdy_n_i && is_write && !devsel_n_o);
            assert (!(isa_req && cfg_we));
        end
        if (past) begin
            // a target abort follows a claimed cycle
            if (!stop_n_o && devsel_n_o && $past(stop_n_o))
                assert (!$past(devsel_n_o));
            // TRDY# is held until the master takes the data
            if ($past(!trdy_n_o && irdy_n_i)) assert (!trdy_n_o && $stable(ad_o));
            // an expansion bus request is held, unchanged, until acknowledged
            if ($past(isa_req && !isa_ack)) begin
                assert (isa_req);
                assert ($stable({isa_we, isa_mem, isa_addr, isa_wdata}));
            end
        end
        cover (past && !trdy_n_o && !is_write);
        cover (past && isa_req && isa_ack && isa_addr[1:0] == 2'd3);
        cover (past && !stop_n_o && devsel_n_o);
    end
endmodule
