// Intel 82378IB System I/O: PCI target and master, ISA bus controller,
// AT-compatible blocks with extended and scatter/gather DMA, ISA bus masters,
// the line and posted write buffers, decoders, arbiter and BIOS timer.
`default_nettype none
module intel_82378ib #(
    parameter logic [7:0] REVISION = 8'h00
) (
    input  wire logic        clk,          // PCICLK
    input  wire logic        rst_n,        // PCIRST#

    input  wire logic        idsel,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    input  wire logic        trdy_n_i,     // seen as master
    input  wire logic        stop_n_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             master_oe,    // drives FRAME#, IRDY#, C/BE#
    output logic [3:0]       cbe_n_o,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    input  wire logic        serr_n,
    output logic             memcs_n,
    output logic             par_o,        // even parity, a clock after AD
    output logic             par_oe,
    // posted write buffer flushing and guaranteed access time (5.2.3)
    output logic             flshreq_n,
    output logic             memreq_n,
    input  wire logic        memack_n,
    output logic             ubusoe_n,     // utility bus data buffer enable

    // arbiter
    input  wire logic        req0_n, req1_n, cpureq_n,
    output logic             gnt0_n, gnt1_n, cpugnt_n,
    output logic             siognt_n,     // internal, for observation

    // ISA bus
    output logic             sysclk, bale, aen,
    output logic [23:0]      sa,
    output logic             sbhe_n,
    output logic             memr_n, memw_n, smemr_n, smemw_n, ior_n, iow_n,
    output logic [15:0]      sd_o,
    output logic [1:0]       sd_oe,
    input  wire logic [15:0] sd_i,
    input  wire logic        memcs16_n, iocs16_n, iochrdy, zerows_n,
    output logic             refresh_n,
    output logic             tc,           // EOP out, terminal count
    input  wire logic        eop_i,        // EOP in, where a channel asks
    output logic             bios_cs,      // BIOSCS#, active high
    // utility bus chip selects, during I/O cycles
    output logic             cs_rtc, cs_kbc, cs_ide, cs_fdc, cs_com_a,
    output logic             cs_com_b, cs_lpt, cs_port92, cs_cfg_page,
    output logic             cs_cfg_ram,
    output logic             rstdrv,

    // ISA bus master (through a cascade DMA channel): while isa_master is
    // high the SIO releases SA, SBHE#, the commands and AEN stays low
    input  wire logic        master_n,
    input  wire logic [23:0] sa_i,
    input  wire logic        sbhe_n_i,
    input  wire logic        memr_n_i, memw_n_i, ior_n_i, iow_n_i,
    output logic             isa_master,
    output logic             iochrdy_o,    // 0 extends the master's cycle
    output logic             memcs16_o_n,

    input  wire logic        pit_clk,
    input  wire logic [15:0] irq,
    input  wire logic        irq8_n,
    input  wire logic        ferr_irq13,
    output logic             ignne_n,
    output logic             intr,
    output logic             nmi,
    input  wire logic        iochk_n,
    output logic             spkr,
    output logic             alt_a20,
    output logic             alt_rst_n,

    input  wire logic [7:0]  dreq,         // channel 4 is the cascade
    output logic [7:0]       dack_n
);
    logic        cfg_we, set_stabort, set_mabort, set_rtabort, is_write;
    logic        mem_first, isa_to_pci;
    logic        isa_req, isa_we, isa_mem, isa_bios, isa_word, isa_ack;
    logic [23:0] isa_addr;
    logic [15:0] isa_wdata, isa_rdata;
    logic        pci_busy, at_snoop, refresh_req, refresh_done;
    logic        dma_hrq, dma_hlda, dma_ready, dma_done, dma_word, dma_eop;
    logic        dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n;
    logic        dma_eop_input, sg_we, sg_busy, sg_quiet, sg_irq;
    logic        sg_m_req, isa_m_req, op_req, op_stop, op_unmask, op_done;
    logic [2:0]  dma_ch, op_ch;
    logic [3:0]  sg_be;
    logic [7:2]  sg_offset;
    logic [15:0] op_count;
    logic [31:0] sg_wdata, sg_rdata, sg_m_addr, op_addr;
    // verilator lint_off UNUSEDSIGNAL
    logic [31:0] isa_m_addr;              // the buffer takes a dword address
    // verilator lint_on UNUSEDSIGNAL
    logic        gat, fdc_dma_en;
    logic        mst_at_strobe, mst_at_we, mst_req, mst_we;
    logic        smemr_bus, smemw_bus, mst_smemr_n, mst_smemw_n;
    logic [7:0]  mst_at_wdata;
    // verilator lint_off UNUSEDSIGNAL
    logic [31:0] mst_addr;
    // verilator lint_on UNUSEDSIGNAL
    logic [31:0] mst_wdata;
    logic [3:0]  mst_be;
    logic [15:0] isa_sd_o, mst_sd_o;
    logic [1:0]  isa_sd_oe, mst_sd_oe;
    logic        isa_aen, isa_bale;
    logic        sg_fetching, post, wrote, pwb_full, pwb_req, pwb_word, pwb_bios;
    logic [3:0]  post_be;
    logic [23:0] pwb_addr;
    logic [15:0] pwb_wdata;
    logic        lb_req, lb_we, lb_done, lb_pending, lb_flushing;
    logic [31:0] lb_addr, lb_wdata, lb_rdata;
    logic [3:0]  lb_be;
    logic [7:0]  dack_q;
    logic        isa_m_we, t_req, t_we, t_mem, t_word, t_bios;
    logic [23:0] t_addr;
    logic [15:0] t_wdata;
    logic [31:0] isa_m_wdata;
    logic [3:0]  isa_m_be;
    logic [1:0]  dma_timing;
    logic [31:0] dma_addr;
    logic [7:0]  dma_dack_n, icrt;
    logic        m_req, m_we, m_done, m_active, m_ad_oe, bus_req, t_ad_oe;
    logic [31:0] m_addr, m_wdata, m_rdata, m_ad_o, t_ad_o;
    logic [3:0]  m_be;
    logic [7:2]  cfg_addr;
    logic [3:0]  cfg_be, gnt;
    logic [31:0] cfg_wdata, cfg_rdata, mem_addr;
    logic [7:0]  pcicon, icd, byte_wdata, at_rdata, inta_vector;
    logic        port92_en, memcs, bios_hit, bios_positive;
    logic [15:0] io_addr, timer_wdata, timer_count;
    logic [1:0]  timer_we;
    logic        at_claim, at_to_isa, at_local_rd, at_strobe;
    logic        cs_bios_timer, cs_sg, inta_start, inta_done;
    logic [9:0]  ub;

    intel_82378ib_core #(.REVISION(REVISION)) u_core (
        .clk, .rst_n, .cfg_we, .cfg_addr, .cfg_be, .cfg_wdata, .cfg_rdata,
        .pcicon, .gat, .icd, .icrt, .port92_en,
        .set_mabort, .set_rtabort, .set_stabort,
        .pci_addr(mem_addr), .pci_write(is_write), .memcs, .bios_hit,
        .bios_positive, .isa_addr(isa_master ? {8'h00, sa_i} : dma_addr),
        .isa_to_pci,
        .io_addr(isa_master ? sa_i[15:0] : io_addr),
        .io_write(isa_master ? !iow_n_i : is_write),
        .cs_rtc(ub[0]), .cs_kbc(ub[1]), .cs_ide(ub[2]), .cs_fdc(ub[3]),
        .cs_com_a(ub[4]), .cs_com_b(ub[5]), .cs_lpt(ub[6]),
        .cs_port92(ub[7]), .cs_cfg_page(ub[8]), .cs_cfg_ram(ub[9]),
        .cs_bios_timer, .cs_sg,
        .timer_we, .timer_wdata, .timer_count,
        .arb_req({!req1_n, !cpureq_n, !req0_n, bus_req}),
        .frame(!frame_n_i || m_active && !frame_n_o),
        .irdy(!irdy_n_i || m_active && !irdy_n_o), .arb_gnt(gnt)
    );
    assign memcs_n = !(mem_first && memcs);   // one clock (5.5, figure 5-49)
    assign {gnt1_n, cpugnt_n, gnt0_n, siognt_n} = ~gnt;
    assign {cs_cfg_ram, cs_cfg_page, cs_port92, cs_lpt, cs_com_b, cs_com_a,
            cs_fdc, cs_ide, cs_kbc, cs_rtc}
        = (!aen && (isa_master ? !(ior_n_i && iow_n_i)
                               : !(ior_n && iow_n))) ? ub : 10'h0;
    assign bios_cs = isa_bios && !(memr_n && memw_n) && !aen;
    assign rstdrv = !rst_n || icd[3];

    sio_pci_target u_pci (
        .clk, .rst_n, .idsel, .frame_n_i, .irdy_n_i, .devsel_n_i, .ad_i,
        .cbe_n_i, .devsel_n_o, .trdy_n_o, .stop_n_o, .ad_o(t_ad_o),
        .ad_oe(t_ad_oe), .pcicon, .own_cycle(m_active),
        .dma_active(dma_hlda || sg_busy || pwb_full || lb_flushing), .post,
        .post_be, .wrote, .sg_we, .sg_offset, .sg_be,
        .sg_wdata, .sg_rdata,
        .busy(pci_busy), .at_snoop, .isa_word(t_word),
        .set_stabort, .cfg_we, .cfg_addr, .cfg_be, .cfg_wdata, .cfg_rdata,
        .mem_addr, .mem_first, .is_write, .bios_hit, .bios_positive,
        .io_addr, .at_claim, .at_to_isa, .at_local_rd, .at_strobe,
        .byte_wdata, .at_rdata, .cs_bios_timer, .cs_sg, .timer_we,
        .timer_wdata, .timer_count, .inta_start, .inta_done, .inta_vector,
        .isa_req(t_req), .isa_we(t_we), .isa_mem(t_mem), .isa_bios(t_bios),
        .isa_addr(t_addr), .isa_wdata(t_wdata), .isa_ack, .isa_rdata
    );
    sio_at u_at (
        .clk, .rst_n, .icd, .port92_en,
        .addr(isa_master ? sa_i[15:0] : io_addr),
        .we(isa_master ? mst_at_we : is_write),
        .claim(at_claim), .to_isa(at_to_isa), .local_rd(at_local_rd),
        .snoop(at_snoop), .refresh_req, .refresh_done,
        .strobe(isa_master ? mst_at_strobe : at_strobe),
        .wdata(isa_master ? mst_at_wdata : byte_wdata), .rdata(at_rdata),
        .inta_start, .inta_done, .inta_vector, .pit_clk, .irq, .irq8_n,
        .ferr_irq13, .fdc_dma_en, .ignne_n, .intr, .nmi, .serr_n, .iochk_n, .spkr,
        .alt_a20, .alt_rst_n, .dreq, .dack_n(dma_dack_n), .dma_hrq, .dma_hlda,
        .dma_ready, .dma_addr, .dma_memr_n, .dma_memw_n, .dma_ior_n,
        .dma_iow_n, .dma_done, .dma_word, .dma_eop, .dma_timing, .dma_eop_input, .eop_i,
        .dma_ch, .op_req, .op_stop, .op_unmask, .op_ch, .op_addr, .op_count,
        .op_done, .sg_irq
    );
    // Descriptor fetches and DMA data share the PCI master; the two never
    // run at once, because a fetch needs the DMA controllers off the bus.
    sio_sg u_sg (
        .clk, .rst_n, .we(sg_we), .offset(sg_offset), .be(sg_be),
        .wdata(sg_wdata), .rdata(sg_rdata), .ch(dma_ch), .xfer_done(dma_done),
        .xfer_tc(dma_eop), .hlda(dma_hlda), .pci_busy(pci_busy || lb_pending),
        .busy(sg_busy),
        .quiet(sg_quiet), .irq(sg_irq), .fetching(sg_fetching), .m_req(sg_m_req), .m_addr(sg_m_addr),
        .m_done, .m_rdata, .op_req, .op_stop, .op_unmask, .op_ch, .op_addr,
        .op_count, .op_done
    );
    // DMA data goes through the line buffer; the PCI master serves it and
    // the descriptor fetches.
    always_ff @(posedge clk) dack_q <= !rst_n ? 8'hFF : dma_dack_n;
    sio_lbuf u_lbuf (
        .clk, .rst_n, .wide(isa_master ? pcicon[1] : pcicon[0]), .release_bus(dma_dack_n != dack_q),
        .invalidate(wrote), .pending(lb_pending), .flushing(lb_flushing),
        .req(isa_master ? mst_req : isa_m_req),
        .we(isa_master ? mst_we : isa_m_we),
        .addr(isa_master ? mst_addr[31:2] : isa_m_addr[31:2]),
        .be(isa_master ? mst_be : isa_m_be),
        .wdata(isa_master ? mst_wdata : isa_m_wdata), .done(lb_done),
        .rdata(lb_rdata),
        .p_req(lb_req), .p_we(lb_we), .p_addr(lb_addr), .p_be(lb_be),
        .p_wdata(lb_wdata), .p_done(m_done && !sg_fetching), .p_rdata(m_rdata)
    );
    assign m_req   = lb_req || sg_m_req;
    assign m_we    = lb_req && lb_we;
    assign m_addr  = sg_m_req ? sg_m_addr : lb_addr;
    assign m_be    = sg_m_req ? 4'hF : lb_be;
    assign m_wdata = lb_wdata;

    // An ISA master holds the bus through its cascade channel.
    assign isa_master = !master_n && dma_hlda;
    sio_isamaster u_mst (
        .clk, .rst_n, .active(isa_master), .sa(sa_i), .sbhe_n(sbhe_n_i),
        .memr_n(memr_n_i), .memw_n(memw_n_i), .ior_n(ior_n_i),
        .iow_n(iow_n_i), .sd_i, .memcs16_n, .iocs16_n, .to_pci(isa_to_pci),
        .at_claim, .at_snoop, .at_rdata, .iochrdy_o, .memcs16_o_n,
        .smemr_n(mst_smemr_n), .smemw_n(mst_smemw_n), .sd_o(mst_sd_o),
        .sd_oe(mst_sd_oe), .at_strobe(mst_at_strobe), .at_we(mst_at_we),
        .at_wdata(mst_at_wdata), .m_req(mst_req), .m_we(mst_we),
        .m_addr(mst_addr), .m_be(mst_be), .m_wdata(mst_wdata),
        .m_done(lb_done), .m_rdata(lb_rdata)
    );
    assign aen     = isa_aen && !isa_master;
    assign bale    = isa_bale || isa_master;
    assign smemr_n = isa_master ? mst_smemr_n : smemr_bus;
    assign smemw_n = isa_master ? mst_smemw_n : smemw_bus;
    assign sd_o    = isa_master ? mst_sd_o : isa_sd_o;
    assign sd_oe   = isa_master ? mst_sd_oe : isa_sd_oe;

    sio_pwb u_pwb (
        .clk, .rst_n, .load(post), .load_addr(mem_addr[23:2]),
        .load_be(post_be), .load_data(ad_i), .load_bios(bios_hit),
        .full(pwb_full), .isa_req(pwb_req), .isa_word(pwb_word),
        .isa_bios(pwb_bios), .isa_addr(pwb_addr), .isa_wdata(pwb_wdata),
        .isa_ack
    );
    // the target retries while the buffer is full, so only one asks
    assign isa_req   = pwb_full ? pwb_req : t_req;
    assign isa_we    = pwb_full || t_we;
    assign isa_mem   = pwb_full || t_mem;
    assign isa_word  = pwb_full ? pwb_word : t_word;
    assign isa_bios  = pwb_full ? pwb_bios : t_bios;
    assign isa_addr  = pwb_full ? pwb_addr : t_addr;
    assign isa_wdata = pwb_full ? pwb_wdata : t_wdata;
    sio_isa u_isa (
        .clk, .rst_n, .icd, .icrt, .req(isa_req), .we(isa_we), .mem(isa_mem),
        .word(isa_word), .addr(isa_addr), .wdata(isa_wdata), .ack(isa_ack),
        .rdata(isa_rdata), .pci_busy(pci_busy || pwb_full), .refresh_req, .refresh_done,
        .mem_ack(!memack_n), .hrq(dma_hrq), .hlda(dma_hlda), .dma_memr_n, .dma_memw_n, .dma_ior_n,
        .dma_iow_n, .dma_word, .dma_timing,
        .dma_quiet(dma_eop_input || sg_quiet), .sg_busy, .dma_addr, .dma_to_pci(isa_to_pci),
        .dma_dack_n, .dma_eop, .dma_done, .dma_ready, .m_req(isa_m_req),
        .m_we(isa_m_we), .m_addr(isa_m_addr), .m_be(isa_m_be), .m_wdata(isa_m_wdata),
        .m_done(lb_done), .m_rdata(lb_rdata), .sysclk, .bale(isa_bale),
        .aen(isa_aen), .sa,
        .sbhe_n, .memr_n, .memw_n, .smemr_n(smemr_bus),
        .smemw_n(smemw_bus), .ior_n, .iow_n, .sd_o(isa_sd_o),
        .sd_oe(isa_sd_oe), .sd_i, .memcs16_n, .iocs16_n, .iochrdy, .zerows_n, .refresh_n,
        .dack_n, .tc
    );
    sio_pci_master u_master (
        .clk, .rst_n, .req(m_req), .we(m_we), .addr(m_addr), .be(m_be),
        .wdata(m_wdata), .done(m_done), .rdata(m_rdata), .set_mabort,
        .set_rtabort, .bus_req, .bus_gnt(gnt[0]), .frame_n_i, .irdy_n_i,
        .devsel_n_i, .trdy_n_i, .stop_n_i, .ad_i, .active(m_active),
        .frame_n_o, .irdy_n_o, .ad_o(m_ad_o), .ad_oe(m_ad_oe), .cbe_n_o
    );
    assign master_oe = m_active;

    // Parity is generated, not checked (5.1.5).
    always_ff @(posedge clk) begin
        par_o  <= ^{ad_o, m_active ? cbe_n_o : cbe_n_i};
        par_oe <= rst_n && ad_oe;
    end
    // Before DMA or an ISA master gets the bus the system flushes its posted
    // write buffers; in guaranteed access time mode memory is reserved too.
    assign flshreq_n = !(dma_hrq || dma_hlda);
    assign memreq_n  = !(gat && (dma_hrq || dma_hlda));
    // The utility bus buffer: its devices' cycles, and floppy DMA.
    assign ubusoe_n = !(cs_rtc || cs_kbc || cs_ide || cs_fdc || cs_com_a
                        || cs_com_b || cs_lpt || cs_cfg_page || cs_cfg_ram
                        || bios_cs || fdc_dma_en && !dack_n[2]);
    assign ad_oe = t_ad_oe || m_ad_oe;
    assign ad_o  = m_ad_oe ? m_ad_o : t_ad_o;
endmodule
`default_nettype wire
