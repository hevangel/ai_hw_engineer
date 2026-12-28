// Target-side PCI protocol and the expansion bus handshake, for any inputs.
module sio_pci_target_props (input logic clk);
    (* anyseq *) logic        idsel, frame_n_i, irdy_n_i, devsel_n_i;
    (* anyseq *) logic [31:0] ad_i, cfg_rdata;
    (* anyseq *) logic [3:0]  cbe_n_i;
    (* anyseq *) logic [7:0]  pcicon, at_rdata, inta_vector;
    (* anyseq *) logic [15:0] isa_rdata;
    (* anyseq *) logic        own_cycle, dma_active, at_snoop, lock_n_i;
    logic        retrying, locked, want_isa, served;
    (* anyseq *) logic        bios_hit, bios_positive, at_claim, at_to_isa,
                              at_local_rd, cs_bios_timer, cs_sg, inta_done,
                              isa_ack;
    (* anyseq *) logic [15:0] timer_count;
    (* anyseq *) logic [31:0] sg_rdata;
    logic        sg_we, post, wrote;
    logic [3:0]  post_be;
    logic [7:2]  sg_offset;
    logic [3:0]  sg_be;
    logic [31:0] sg_wdata;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        devsel_n_o, trdy_n_o, stop_n_o, ad_oe, set_stabort, cfg_we;
    logic        mem_first, is_write, at_strobe, inta_start;
    logic        isa_req, isa_we, isa_mem, isa_bios;
    logic [31:0] ad_o, cfg_wdata, mem_addr;
    logic [7:2]  cfg_addr;
    logic [3:0]  cfg_be;
    logic [15:0] io_addr, timer_wdata;
    logic [7:0]  byte_wdata;
    logic [15:0] isa_wdata;
    logic        busy, isa_word;
    logic [1:0]  timer_we;
    logic [23:0] isa_addr;

    sio_pci_target dut (.*);

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // the decoders are combinational: stable while the address is
        if (past && $stable(io_addr) && $stable(is_write))
            assume ($stable({at_claim, at_to_isa, at_local_rd, cs_bios_timer,
                             cs_sg, at_snoop}));
        if (rst_n) begin
            assert (trdy_n_o || !devsel_n_o);          // TRDY# needs DEVSEL#
            if (ad_oe) assert (!trdy_n_o && !is_write);
            if (cfg_we) assert (!irdy_n_i && is_write && !devsel_n_o);
            assert (!(isa_req && cfg_we));
            if (want_isa) assert (dma_active);
            if (retrying) assert (!stop_n_o && trdy_n_o);
            if (post) assert (!dma_active && is_write && !isa_req);
            if (sg_we) assert (!irdy_n_i && is_write && !dma_active);
            if (isa_req) assert (busy);
            if (isa_req && isa_word) assert (!isa_addr[0]);
        end
        if (past) begin
            // MEMCS# is decoded in one clock only
            if ($past(mem_first)) assert (!mem_first);
            // a target abort follows a claimed cycle
            if (!stop_n_o && devsel_n_o && $past(stop_n_o))
                assert (!$past(devsel_n_o));
            // TRDY# is held until the master takes the data
            if ($past(!trdy_n_o && irdy_n_i)) assert (!trdy_n_o && $stable(ad_o));
            // an expansion bus request is held, unchanged, until acknowledged
            if ($past(isa_req && !isa_ack)) begin
                assert (isa_req);
                assert ($stable({isa_we, isa_mem, isa_addr, isa_wdata, isa_word}));
            end
        end
        cover (past && !trdy_n_o && !is_write);
        cover (past && post);
        cover (past && isa_req && isa_ack && isa_addr[1:0] == 2'd3);
        cover (past && isa_req && isa_ack && isa_word);
        cover (past && !stop_n_o && !devsel_n_o && trdy_n_o);
        cover (past && !stop_n_o && devsel_n_o);
        cover (past && locked && retrying);
    end
endmodule
