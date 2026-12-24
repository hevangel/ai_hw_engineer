// Intel 82378IB System I/O: PCI target, AT-compatible blocks, decoders,
// arbiter and BIOS timer. Expansion bus accesses leave on a byte-wide
// request/acknowledge port; ISA timing, ISA masters and the PCI master used
// by DMA are not modelled.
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
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    input  wire logic        serr_n,
    output logic             memcs_n,

    // arbiter
    input  wire logic        req0_n, req1_n, cpureq_n,
    output logic             gnt0_n, gnt1_n, cpugnt_n,
    output logic             siognt_n,     // internal, for observation

    // expansion bus
    output logic             isa_req, isa_we, isa_mem, isa_bios,
    output logic [23:0]      isa_addr,
    output logic [7:0]       isa_wdata,
    input  wire logic        isa_ack,
    input  wire logic [7:0]  isa_rdata,
    // utility bus chip selects, during I/O cycles
    output logic             cs_rtc, cs_kbc, cs_ide, cs_fdc, cs_com_a,
    output logic             cs_com_b, cs_lpt, cs_port92, cs_cfg_page,
    output logic             cs_cfg_ram,
    output logic             rstdrv,

    // ISA master address decode
    input  wire logic [31:0] isa_master_addr,
    output logic             isa_to_pci,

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

    input  wire logic [7:0]  dreq,
    output logic [7:0]       dack_n,
    output logic             dma_hrq,
    input  wire logic        dma_hlda,
    input  wire logic        dma_ready,
    output logic [31:0]      dma_addr,
    output logic             dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n,
    output logic             dma_done, dma_word
);
    logic        cfg_we, set_stabort, is_write, mem_cycle;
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
        .pcicon, .icd, .port92_en,
        .set_mabort(1'b0), .set_rtabort(1'b0), .set_stabort,
        .pci_addr(mem_addr), .pci_write(is_write), .memcs, .bios_hit,
        .bios_positive, .isa_addr(isa_master_addr), .isa_to_pci,
        .io_addr, .io_write(is_write),
        .cs_rtc(ub[0]), .cs_kbc(ub[1]), .cs_ide(ub[2]), .cs_fdc(ub[3]),
        .cs_com_a(ub[4]), .cs_com_b(ub[5]), .cs_lpt(ub[6]),
        .cs_port92(ub[7]), .cs_cfg_page(ub[8]), .cs_cfg_ram(ub[9]),
        .cs_bios_timer, .cs_sg,
        .timer_we, .timer_wdata, .timer_count,
        .arb_req({!req1_n, !cpureq_n, !req0_n, dma_hrq}),
        .frame(!frame_n_i), .irdy(!irdy_n_i), .arb_gnt(gnt)
    );
    assign memcs_n = !(mem_cycle && memcs);
    assign {gnt1_n, cpugnt_n, gnt0_n, siognt_n} = ~gnt;
    assign {cs_cfg_ram, cs_cfg_page, cs_port92, cs_lpt, cs_com_b, cs_com_a,
            cs_fdc, cs_ide, cs_kbc, cs_rtc} = (isa_req && !isa_mem) ? ub : 10'h0;
    assign rstdrv = !rst_n || icd[3];

    sio_pci_target u_pci (
        .clk, .rst_n, .idsel, .frame_n_i, .irdy_n_i, .devsel_n_i, .ad_i,
        .cbe_n_i, .devsel_n_o, .trdy_n_o, .stop_n_o, .ad_o, .ad_oe, .pcicon,
        .set_stabort, .cfg_we, .cfg_addr, .cfg_be, .cfg_wdata, .cfg_rdata,
        .mem_addr, .mem_cycle, .is_write, .bios_hit, .bios_positive,
        .io_addr, .at_claim, .at_to_isa, .at_local_rd, .at_strobe,
        .byte_wdata, .at_rdata, .cs_bios_timer, .cs_sg, .timer_we,
        .timer_wdata, .timer_count, .inta_start, .inta_done, .inta_vector,
        .isa_req, .isa_we, .isa_mem, .isa_bios, .isa_addr, .isa_wdata,
        .isa_ack, .isa_rdata
    );
    sio_at u_at (
        .clk, .rst_n, .icd, .port92_en, .addr(io_addr), .we(is_write),
        .claim(at_claim), .to_isa(at_to_isa), .local_rd(at_local_rd),
        .strobe(at_strobe), .wdata(byte_wdata), .rdata(at_rdata),
        .inta_start, .inta_done, .inta_vector, .pit_clk, .irq, .irq8_n,
        .ferr_irq13, .ignne_n, .intr, .nmi, .serr_n, .iochk_n, .spkr,
        .alt_a20, .alt_rst_n, .dreq, .dack_n, .dma_hrq, .dma_hlda, .dma_ready,
        .dma_addr, .dma_memr_n, .dma_memw_n, .dma_ior_n, .dma_iow_n,
        .dma_done, .dma_word
    );
endmodule
`default_nettype wire
