`timescale 1ns/1ps
// Register and address-decode core of the Intel 82424TX CDC: the I/O ports,
// configuration space and memory decoder. No host, cache, DRAM or PCI bus
// timing yet.
module intel_82424tx_core #(
    parameter logic [2:0] CPU_TYPE = 3'b010,
    parameter logic [2:0] L2_STRAP = 3'b111
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // CPU I/O, one byte; io_req is one clock
    input  wire logic        io_req,
    input  wire logic        io_we,
    input  wire logic [15:0] io_addr,
    input  wire logic [7:0]  io_wdata,
    output logic             io_claim,
    output logic [7:0]       io_rdata,
    output logic             cfg_fwd,
    output logic [31:0]      cfg_ad,
    output logic             cpurst_req,
    output logic             init_req,
    output logic             deturbo,
    // CPU memory cycle
    input  wire logic [31:0] mem_addr,
    input  wire logic        mem_we,
    input  wire logic        mem_code,
    input  wire logic        smiact,
    output logic             mem_to_dram,
    output logic [2:0]       mem_row,
    output logic             mem_cacheable,
    // the same map for a PCI master's address
    input  wire logic [31:0] pci_addr,
    input  wire logic        pci_we,
    output logic             pci_to_dram,
    output logic [2:0]       pci_row,
    // status from the bus interfaces
    input  wire logic        ev_target_abort,
    input  wire logic        ev_master_abort,
    input  wire logic        ev_shutdown,
    output logic             pci_mem_access_en,
    output logic [5:0]       dram_mode,
    output logic [7:0]       hbc,            // 53h, host posting
    output logic [7:0]       pbc,            // 54h, PCI posting and bursts
    output logic [3:0]       mlt,            // 0Dh, latency timer
    // second level cache: its register, and the row of a line written back
    output logic [7:0]       scc,
    input  wire logic [31:0] v_addr,
    output logic             v_ok,
    output logic [2:0]       v_row
);
    logic            cfg_sel, port_claim, l1_en;
    logic [7:0]      port_rdata, reg_rdata, smram;
    logic [6:0][7:0] pam;
    logic [4:0][7:0] drb;

    cdc_io u_io (
        .clk, .rst_n, .io_req, .io_we, .io_addr, .io_wdata,
        .io_claim(port_claim), .io_rdata(port_rdata), .cfg_sel, .cfg_fwd,
        .cfg_ad, .cpurst_req, .init_req, .deturbo
    );
    cdc_cfg #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_cfg (
        .clk, .rst_n, .we(cfg_sel && io_we), .addr(io_addr[7:0]),
        .wdata(io_wdata), .rdata(reg_rdata), .ev_target_abort, .ev_master_abort,
        .ev_shutdown,
        .mem_access_en(pci_mem_access_en), .l1_en, .scc, .pam, .drb, .smram,
        .dram_mode, .hbc, .pbc, .mlt
    );
    cdc_memdec u_memdec (
        .addr(mem_addr), .we(mem_we), .code(mem_code), .smiact, .l1_en, .pam,
        .drb, .smram, .to_dram(mem_to_dram), .row(mem_row),
        .cacheable(mem_cacheable), .ram()
    );

    assign io_claim = port_claim;
    assign io_rdata = cfg_sel ? reg_rdata : port_rdata;

    cdc_memdec u_pci_dec (
        .addr(pci_addr), .we(pci_we), .code(1'b0), .smiact(1'b0),
        .l1_en(1'b0), .pam, .drb, .smram, .to_dram(pci_to_dram),
        .row(pci_row), .cacheable(), .ram());

    cdc_memdec u_victim_dec (
        .addr(v_addr), .we(1'b1), .code(1'b0), .smiact(1'b0), .l1_en(1'b0),
        .pam, .drb, .smram, .to_dram(), .row(v_row), .cacheable(), .ram(v_ok));

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    logic f_video;
    assign f_video = mem_addr[31:17] == 15'h0005;

    always_comb if (rst_n) begin
        // Caching and DRAM rows
        if (mem_cacheable) assert (mem_to_dram && !mem_we && !f_video);
        if (mem_to_dram) begin
            assert (mem_addr[31:28] == 4'h0);
            assert (mem_row <= 3'd4);
            assert (mem_addr[27:20] < drb[mem_row]);
            for (int i = 0; i < 5; i++)
                if (3'(i) < mem_row) assert (mem_addr[27:20] >= drb[i]);
        end
        if (f_video && mem_to_dram) assert (smram[3]);
        if (f_video && !smiact && !smram[6]) assert (!mem_to_dram);
    end

    // A locked SMRAM stays locked, closed, and as enabled as it was.
    always_ff @(posedge clk) if (f_past && rst_n) begin
        if ($past(smram[4]))
            assert (smram[4] && !smram[6] && smram[3] == $past(smram[3]));
        cover (smram[4] && f_video && mem_to_dram && smiact);
        cover (mem_to_dram && mem_row == 3'd4 && mem_cacheable);
        cover (cfg_fwd && cfg_ad[1:0] == 2'b01);
        cover (cpurst_req);
    end
`endif
endmodule
