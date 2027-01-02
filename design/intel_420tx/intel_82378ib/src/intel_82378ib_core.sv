// The parts of the Intel 82378IB System I/O that are particular to it:
// configuration space, memory and I/O decoding, the PCI arbiter and the BIOS
// timer. The PCI and ISA bus interfaces and the AT-compatible DMA, timer and
// interrupt blocks are not part of this module.
`default_nettype none
module intel_82378ib_core #(
    parameter logic [7:0] REVISION = 8'h00
) (
    input  wire logic        clk,             // PCICLK
    input  wire logic        rst_n,           // PCIRST#
    // configuration registers
    input  wire logic        cfg_we,
    input  wire logic [7:2]  cfg_addr,
    input  wire logic [3:0]  cfg_be,
    input  wire logic [31:0] cfg_wdata,
    output logic [31:0]      cfg_rdata,
    output logic [7:0]       pcicon,          // 40h
    output logic             gat,             // 41h bit 0: guaranteed access
    output logic [7:0]       icd,             // 4Dh
    output logic [7:0]       icrt,            // 4Ch
    output logic             port92_en,       // 4Fh bit 6
    input  wire logic        set_mabort, set_rtabort, set_stabort,
    // memory decode
    input  wire logic [31:0] pci_addr,
    input  wire logic        pci_write,
    output logic             memcs, bios_hit, bios_positive,
    input  wire logic [31:0] isa_addr,
    output logic             isa_to_pci,
    // I/O decode
    input  wire logic [15:0] io_addr,
    input  wire logic        io_write,
    output logic             cs_rtc, cs_kbc, cs_ide, cs_fdc,
    output logic             cs_com_a, cs_com_b, cs_lpt, cs_port92,
    output logic             cs_cfg_page, cs_cfg_ram,
    output logic             cs_bios_timer, cs_sg,
    // BIOS timer data port
    input  wire logic [1:0]  timer_we,
    input  wire logic [15:0] timer_wdata,
    output logic [15:0]      timer_count,
    // ISA master or DMA address inside the BIOS ranges
    output logic             isa_bios_range,
    output logic             cs_ide_alt,      // 3F6h/376h half of cs_ide
    // PCI arbiter: SIO, REQ0#, CPUREQ#, REQ1#
    input  wire logic [3:0]  arb_req,
    input  wire logic        frame, irdy, trdy, stop, devsel, lock,
    input  wire logic        sio_retry, sio_blocked, gat_hold,
    output logic [3:0]       arb_gnt,
    output logic             park,            // 41h bit 2
    output logic             resume
);
    logic [1023:0] cfg;
    logic [15:0]   timer_base;
    assign pcicon    = cfg[8*'h40 +: 8];
    assign gat       = cfg[8*'h41];
    assign icd       = cfg[8*'h4D +: 8];
    assign icrt      = cfg[8*'h4C +: 8];
    assign port92_en = cfg[8*'h4F + 6];
    assign park      = cfg[8*'h41 + 2];
    sio_cfg #(.REVISION(REVISION)) u_cfg (
        .clk, .rst_n, .we(cfg_we), .addr(cfg_addr), .be(cfg_be),
        .wdata(cfg_wdata), .rdata(cfg_rdata), .set_mabort, .set_rtabort,
        .set_stabort, .cfg, .timer_base
    );
    sio_memdec u_memdec (
        .cfg, .pci_addr, .isa_addr, .pci_write, .memcs, .bios_hit,
        .bios_positive, .isa_to_pci, .isa_bios_range
    );
    sio_iodec u_iodec (
        .cfg, .timer_base, .addr(io_addr), .write(io_write), .cs_rtc, .cs_kbc,
        .cs_ide, .cs_fdc, .cs_com_a, .cs_com_b, .cs_lpt, .cs_port92,
        .cs_cfg_page, .cs_cfg_ram, .cs_bios_timer, .cs_sg, .cs_ide_alt
    );
    sio_bios_timer u_timer (
        .clk, .rst_n, .div3(cfg[8*'h4D +: 3] == 3'b001), .we(timer_we),
        .wdata(timer_wdata), .count(timer_count)
    );
    sio_arbiter u_arb (
        .clk, .rst_n, .papc(cfg[8*'h42 +: 8]), .park,
        .bus_lock(cfg[8*'h41 + 1]), .mrt(cfg[8*'h41 + 3 +: 2]),
        .req(arb_req), .frame, .irdy, .trdy, .stop, .devsel, .lock,
        .sio_retry, .sio_blocked, .gat_hold, .gnt(arb_gnt), .resume
    );
endmodule
`default_nettype wire
