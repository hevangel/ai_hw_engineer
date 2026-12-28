// AMD-645 peripheral bus controller: PCI configuration space of its four
// functions, PCI-ISA legacy I/O (two 8259, two 8237, 8254, MC146818-style
// RTC, port 61h/92h, DMA page registers), interrupt steering, two bus-master
// IDE channels, the USB register file and ACPI power management.
//
// The PCI side is a transaction port (one configuration dword or one I/O byte
// per request); amd645_pci puts the PCI pins on it. ISA and XD bus timing are
// not modelled. With XD_STRAPS bit 0 clear the keyboard controller is external
// and ports 60h/64h only raise kbc_cs.
`default_nettype none
module amd645_top #(
    parameter logic [7:0] REVISION  = 8'h00,
    parameter logic [7:0] XD_STRAPS = 8'h05  // 5Ah: internal RTC and KBC
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        pit_clk,       // 1.19318 MHz square wave
    input  wire logic        rtc_tick,      // RTC oscillator enable
    input  wire logic        pm_tick,       // 3.579545 MHz enable
    input  wire logic        usb_tick,      // 12 MHz enable

    // configuration cycles addressed to this device
    input  wire logic        cfg_req,
    input  wire logic        cfg_we,
    input  wire logic [2:0]  cfg_func,
    input  wire logic [7:2]  cfg_reg,
    input  wire logic [3:0]  cfg_be,
    input  wire logic [31:0] cfg_wdata,
    output logic [31:0]      cfg_rdata,
    output logic             cfg_present,

    // I/O cycles, one byte each
    input  wire logic        io_req,        // held until io_ack
    input  wire logic        io_we,
    input  wire logic [15:0] io_addr,
    input  wire logic [7:0]  io_wdata,
    output logic             io_ack,
    output logic             io_claim,      // with io_ack: decoded internally
    output logic [7:0]       io_rdata,
    output logic             kbc_cs,
    output logic [1:0]       ide_cs,        // primary, secondary task file

    // interrupts
    input  wire logic [15:0] isa_irq,       // lines 1, 3-7, 9-12, 14, 15
    input  wire logic [3:0]  pirq_n,
    input  wire logic [2:0]  mirq,
    input  wire logic        usb_irq,
    output logic             intr,
    input  wire logic        inta_n,
    output logic [7:0]       int_vector,

    // ISA DMA
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0]  dreq,          // channel 4 is the cascade
    // verilator lint_on UNUSEDSIGNAL
    output logic [7:0]       dack_n,
    input  wire logic        dma_hlda,
    output logic             dma_hrq,
    output logic [23:0]      dma_addr,
    output logic             dma_memr_n,
    output logic             dma_memw_n,
    output logic             dma_ior_n,
    output logic             dma_iow_n,
    input  wire logic        dma_ready,     // low inserts wait states
    output logic             dma_done,      // one cycle per byte or word
    output logic             dma_word,      // 16-bit channel (5-7) active

    // IDE bus masters, 0 = primary, 1 = secondary
    input  wire logic [1:0]  ide_irq,
    output logic [1:0]       ide_mem_req,
    output logic [1:0]       ide_mem_we,
    output logic [63:0]      ide_mem_addr,
    output logic [7:0]       ide_mem_be,
    output logic [63:0]      ide_mem_wdata,
    input  wire logic [1:0]  ide_mem_ack,
    input  wire logic [31:0] ide_mem_rdata,
    output logic             ide_bm_en,     // function 1 bus master enable
    input  wire logic [1:0]  ide_dmarq,
    output logic [1:0]       ide_dmack,
    output logic [1:0]       ide_dior,
    output logic [1:0]       ide_diow,
    input  wire logic [31:0] ide_dd_i,
    output logic [31:0]      ide_dd_o,

    // power management and board signals
    input  wire logic         kbd_valid,
    input  wire logic[7:0]    kbd_data,
    output logic              kbd_ready,
    output logic              kbd_tx_valid,
    output logic     [7:0]    kbd_tx,
    input  wire logic         mouse_valid,
    input  wire logic[7:0]    mouse_data,
    output logic              mouse_ready,
    output logic              mouse_tx_valid,
    output logic     [7:0]    mouse_tx,
    input  wire logic         keylock_n,
    input  wire logic[1:0]    ide_iordy,
    output logic     [1:0]    usb_ports,
    output logic              usb_req,
    output logic     [7:0]    usb_pid,
    output logic     [6:0]    usb_dev,
    output logic     [3:0]    usb_endp,
    output logic              usb_toggle,
    output logic     [10:0]   usb_len,
    output logic              usb_tx_valid,
    output logic     [7:0]    usb_tx_data,
    input  wire logic         usb_tx_ready,
    input  wire logic         usb_rx_valid,
    input  wire logic[7:0]    usb_rx_data,
    output logic              usb_rx_ready,
    input  wire logic         usb_resp_valid,
    input  wire logic[1:0]    usb_resp,
    output logic             usb_mem_req,
    output logic             usb_mem_we,
    output logic [31:0]      usb_mem_addr,
    output logic [3:0]       usb_mem_be,
    output logic [31:0]      usb_mem_wdata,
    input  wire logic        usb_mem_ack,
    output logic [7:0]       rom_ctl,       // function 0 offset 43h
    // programmed I/O on the IDE bus: DIOR#/DIOW# are the ide_dior/ide_diow
    // lines with DMACK# negated, DA2-0 and CS3# are shared by both channels
    output logic [2:0]       ide_da,
    output logic             ide_alt,       // control block (CS3#)
    output logic [1:0]       ide_pio,       // this channel's PIO cycle
    input  wire logic        io_wide,       // 16-bit cycle (data register)
    input  wire logic [7:0]  io_wdata_hi,
    output logic [7:0]       io_rdata_hi,
    input  wire logic        pwrbtn_n,
    input  wire logic        bus_master,
    input  wire logic [9:0]  gp_event,
    input  wire logic [1:0]  usb_connected,
    output logic             usb_sof,
    output logic             sci,
    output logic             smi,
    output logic             sleep_req,
    output logic [2:0]       sleep_type,
    output logic             a20gate,
    output logic             cpu_init,      // port 92h fast reset
    output logic             speaker,
    output logic             nmi_mask
);
    // verilator lint_off UNUSEDSIGNAL
    logic [8191:0] cfg;
    // verilator lint_on UNUSEDSIGNAL

    logic [31:0] cfg_rdata_raw;
    amd645_cfg #(.REVISION(REVISION)) u_cfg (
        .clk, .rst_n, .req(cfg_req), .we(cfg_we), .func(cfg_func),
        .regnum(cfg_reg), .be(cfg_be), .wdata(cfg_wdata),
        .rdata(cfg_rdata_raw), .present(cfg_present), .cfg
    );
    // 5Ah latches the XD-bus straps at reset.
    always_comb begin
        cfg_rdata = cfg_rdata_raw;
        if (cfg_present && cfg_func == 3'd0 && cfg_reg == 6'h16)
            cfg_rdata[23:16] = XD_STRAPS;
    end

    // ---- I/O decode -----------------------------------------------
    typedef enum logic [2:0] {IO_IDLE, IO_STROBE, IO_DONE, IO_ACK, IO_PIO} io_state_t;
    io_state_t io_state;
    logic      strobe;
    assign strobe = io_state == IO_STROBE;

    logic [15:8] pm_base;
    logic [15:5] usb_base;
    logic [15:4] bm_base;
    assign pm_base  = cfg[8*'h321 +: 8];
    assign usb_base = cfg[8*'h220 + 5 +: 11];
    assign bm_base  = cfg[8*'h120 + 4 +: 12];

    logic cs_dma1, cs_pic1, cs_pit, cs_portb, cs_rtc, cs_page, cs_92,
          cs_pic2, cs_dma2, cs_elcr, cs_pm, cs_usb, cs_bm, cs_kbc;
    logic low;
    assign low      = io_addr[15:8] == 8'h00;
    assign cs_dma1  = low && io_addr[7:4] == 4'h0;
    assign cs_pic1  = low && io_addr[7:1] == 7'h10;           // 20h-21h
    assign cs_pit   = low && io_addr[7:2] == 6'h10;           // 40h-43h
    assign cs_portb = low && io_addr[7:0] == 8'h61;
    assign cs_rtc   = low && io_addr[7:1] == 7'h38           // 70h-71h
                      && XD_STRAPS[2];
    assign cs_page  = low && io_addr[7:4] == 4'h8;
    assign cs_92    = low && io_addr[7:0] == 8'h92;
    assign cs_pic2  = low && io_addr[7:1] == 7'h50;           // A0h-A1h
    assign cs_dma2  = low && io_addr[7:5] == 3'b110 && !io_addr[0];
    assign cs_elcr  = io_addr[15:1] == 15'h0268 && cfg[8*'h47 + 5];
    assign cs_pm    = cfg[8*'h304] && io_addr[15:8] == pm_base;
    assign cs_usb   = cfg[8*'h204] && !cfg[8*'h48 + 2]
                      && io_addr[15:5] == usb_base;
    assign cs_bm    = cfg[8*'h104] && !cfg[8*'h48 + 1]
                      && io_addr[15:4] == bm_base;

    assign kbc_cs = io_req && low && (io_addr[7:0] == 8'h60 || io_addr[7:0] == 8'h64);
    assign cs_kbc = low && (io_addr[7:0] == 8'h60 || io_addr[7:0] == 8'h64)
                    && XD_STRAPS[0];
    // Legacy task-file ranges, enabled per channel by function 1 40h.
    assign ide_cs[0] = io_req && cfg[8*'h104] && cfg[8*'h140 + 1]
                       && (io_addr[15:3] == 13'h003E || io_addr == 16'h03F6);
    assign ide_cs[1] = io_req && cfg[8*'h104] && cfg[8*'h140 + 0]
                       && (io_addr[15:3] == 13'h002E || io_addr == 16'h0376);

    // PIO mode timing (function 1 4Ch) is not modelled: a fixed strobe.
    localparam logic [2:0] PIO_CLOCKS = 3'd5;
    logic [2:0] pio_cnt;
    logic [1:0] bm_dior, bm_diow, pio_rd, pio_wr;
    logic [15:0] bm_dd [2];
    assign ide_da  = io_addr[2:0];
    assign ide_alt = io_addr[9];
    for (genvar c = 0; c < 2; c++) begin : g_pio
        assign ide_pio[c]  = io_state == IO_PIO && ide_cs[c] && !ide_dmack[c];
        assign pio_rd[c]   = ide_pio[c] && !io_we;
        assign pio_wr[c]   = ide_pio[c] && io_we;
        assign ide_dior[c] = bm_dior[c] || pio_rd[c];
        assign ide_diow[c] = bm_diow[c] || pio_wr[c];
        assign ide_dd_o[16*c +: 16] = pio_wr[c]
                                      ? {io_wide ? io_wdata_hi : 8'h00, io_wdata}
                                      : bm_dd[c];
    end
    logic claim;
    assign claim = cs_dma1 || cs_pic1 || cs_pit || cs_portb || cs_rtc
                   || cs_page || cs_92 || cs_pic2 || cs_dma2 || cs_elcr
                   || cs_pm || cs_usb || cs_bm || cs_kbc || (ide_cs != 2'b00);

    // ---- keyboard and mouse ---------------------------------------
    logic [7:0] kbc_d;
    logic       kbc_irq1, kbc_irq12, kbc_a20, kbc_reset;
    amd645_kbc u_kbc (
        .clk, .rst_n, .wr(strobe && io_we && cs_kbc),
        .rd(strobe && !io_we && cs_kbc), .port64(io_addr[2]),
        .wdata(io_wdata), .rdata(kbc_d), .kbd_valid, .kbd_data, .kbd_ready,
        .kbd_tx_valid, .kbd_tx, .mouse_valid, .mouse_data, .mouse_ready,
        .mouse_tx_valid, .mouse_tx, .keylock_n, .irq1(kbc_irq1),
        .irq12(kbc_irq12), .a20(kbc_a20), .cpu_reset(kbc_reset)
    );

    // ---- interrupts -----------------------------------------------
    // verilator lint_off UNUSEDSIGNAL
    logic [15:0] irq_lines;          // line 2 is the slave cascade
    // verilator lint_on UNUSEDSIGNAL
    logic [2:0]  pit_out;
    logic        rtc_irq_n, sci_int;
    logic [15:0] board_irq;
    logic [3:0]  sci_irq, usb_line;
    logic        uhci_irq;
    assign sci_irq  = cfg[8*'h342 +: 4];
    assign usb_line = cfg[8*'h23C +: 4];
    always_comb begin
        board_irq = isa_irq;
        board_irq[0]  = pit_out[0];
        board_irq[2]  = 1'b0;
        board_irq[8]  = !rtc_irq_n;
        board_irq[1]  = isa_irq[1] | kbc_irq1;
        board_irq[12] = isa_irq[12] | kbc_irq12;
        board_irq[13] = isa_irq[13];
        board_irq[14] = isa_irq[14] | ide_irq[0];
        board_irq[15] = isa_irq[15] | ide_irq[1];
        // PCI interrupt lines of the integrated functions.
        if ((usb_irq || uhci_irq) && cfg[8*'h23C+4 +: 4] == 4'h0) board_irq[usb_line] = 1'b1;
        if (sci_int && sci_irq != 4'd0 && sci_irq != 4'd2) board_irq[sci_irq] = 1'b1;
    end
    amd645_irq_route u_route (
        .r54(cfg[8*'h054 +: 8]), .r55(cfg[8*'h055 +: 8]), .r56(cfg[8*'h056 +: 8]),
        .r57(cfg[8*'h057 +: 8]), .r58(cfg[8*'h058 +: 8]),
        .pirq_n, .mirq, .isa_irq(board_irq), .irq(irq_lines)
    );

    logic       int1, int2;
    logic [15:0] elcr;              // 4D0h/4D1h, enabled by 47h bit 5
    logic        elcr_en;
    assign elcr_en = cfg[8*'h47 + 5];
    logic [2:0] cas_o, cas_oe;
    logic [7:0] pic1_d, pic2_d;
    logic       pic1_oe, pic2_oe;
    intel_8259 u_pic1 (
        .clk, .rst_n, .cs_n(!(strobe && cs_pic1)), .rd_n(!(strobe && !io_we)),
        .wr_n(!(strobe && io_we)), .a0(io_addr[0]), .data_i(io_wdata),
        .data_o(pic1_d), .data_oe(pic1_oe),
        .ir({irq_lines[7:3], int2, irq_lines[1:0]}), .level_i(elcr_en ? elcr[7:0] : 8'h00),
        .int_o(int1), .inta_n,
        .cas_i(3'b000), .cas_o, .cas_oe, .sp_n_i(1'b1), .en_n_o(), .en_n_oe()
    );
    intel_8259 u_pic2 (
        .clk, .rst_n, .cs_n(!(strobe && cs_pic2)), .rd_n(!(strobe && !io_we)),
        .wr_n(!(strobe && io_we)), .a0(io_addr[0]), .data_i(io_wdata),
        .data_o(pic2_d), .data_oe(pic2_oe),
        .ir(irq_lines[15:8]), .level_i(elcr_en ? elcr[15:8] : 8'h00),
        .int_o(int2), .inta_n,
        .cas_i(cas_o & cas_oe), .cas_o(), .cas_oe(), .sp_n_i(1'b0),
        .en_n_o(), .en_n_oe()
    );
    assign intr = int1;
    assign int_vector = pic2_oe ? pic2_d : (pic1_oe ? pic1_d : 8'hFF);

    // ---- timer, port 61h ------------------------------------------
    logic [3:0] port61;
    logic       refresh_toggle, out1_q;
    logic [7:0] pit_d;
    intel_8253_8254 u_pit (
        .clk, .rst_n, .cs_n(!(strobe && cs_pit)), .rd_n(!(strobe && !io_we)),
        .wr_n(!(strobe && io_we)), .addr(io_addr[1:0]), .data_i(io_wdata),
        .data_o(pit_d), .data_oe(), .counter_clk_i({3{pit_clk}}),
        .gate_i({port61[0], 2'b11}), .out_o(pit_out)
    );
    assign speaker = pit_out[2] && port61[1];

    // ---- RTC ------------------------------------------------------
    logic       rtc_idx, rtc_dat;
    logic [7:0] rtc_q;
    assign rtc_idx = cs_rtc && !io_addr[0];
    assign rtc_dat = cs_rtc && io_addr[0];
    motorola_mc146818 u_rtc (
        .clk, .rst_n, .tick_i(rtc_tick), .ce_n_i(1'b0),
        .as_i(strobe && rtc_idx && io_we), .ds_i(strobe && rtc_dat),
        .rw_i(!io_we), .ad_i(io_wdata), .ad_o(rtc_q), .ad_oe_o(),
        .reset_n_i(1'b1), .ps_i(1'b1), .irq_n_o(rtc_irq_n), .sqw_o(),
        .dbg_addr_i(6'd0), .dbg_data_o()
    );

    // ---- ISA DMA --------------------------------------------------
    logic [3:0]  dack1, dack2;
    logic        hrq1, hrq2, aen1;
    logic [15:0] a1, a2;
    logic [7:0]  d1, d2;
    logic        mr1, mw1, ir1, iw1, mr2, mw2, ir2, iw2;
    logic [1:0]  ch1, ch2;
    logic        tv1, tv2;
    assign dma_done  = aen1 ? tv1 : tv2;
    assign dma_word  = !aen1;
    assign ide_bm_en = cfg[8*'h104 + 2];
    intel_8237 u_dma1 (
        .by_bytes(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .single_byte(), /* verilator lint_on PINCONNECTEMPTY */ .preempt(1'b0), .cascade_access(1'b0), .req_hide(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .req_active(), .req_pending(), /* verilator lint_on PINCONNECTEMPTY */ .clk, .rst_n, .cs_n(!(strobe && cs_dma1)), .ior_n(!(strobe && !io_we)),
        .iow_n(!(strobe && io_we)), .reg_addr(io_addr[3:0]), .data_i(io_wdata),
        .data_o(d1), .data_oe(), .dreq(dreq[3:0]), .dack(dack1), .hrq(hrq1),
        .hlda(!dack2[0]), .ready(dma_ready), .eop_n(1'b1), .eop_out_n(),
        .dma_addr(a1), .addr_oe(), .adstb(), .aen(aen1), .memr_n(mr1),
        .memw_n(mw1), .dma_ior_n(ir1), .dma_iow_n(iw1), .transfer_valid(tv1),
        .transfer_channel(ch1)
    );
    intel_8237 u_dma2 (
        .by_bytes(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .single_byte(), /* verilator lint_on PINCONNECTEMPTY */ .preempt(1'b0), .cascade_access(1'b0), .req_hide(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .req_active(), .req_pending(), /* verilator lint_on PINCONNECTEMPTY */ .clk, .rst_n, .cs_n(!(strobe && cs_dma2)), .ior_n(!(strobe && !io_we)),
        .iow_n(!(strobe && io_we)), .reg_addr(io_addr[4:1]), .data_i(io_wdata),
        .data_o(d2), .data_oe(), .dreq({dreq[7:5], hrq1}), .dack(dack2),
        .hrq(hrq2), .hlda(dma_hlda), .ready(dma_ready), .eop_n(1'b1), .eop_out_n(),
        .dma_addr(a2), .addr_oe(), .adstb(), .aen(), .memr_n(mr2),
        .memw_n(mw2), .dma_ior_n(ir2), .dma_iow_n(iw2), .transfer_valid(tv2),
        .transfer_channel(ch2)
    );
    assign dma_hrq = hrq2;
    assign dack_n  = {dack2[3:1], 1'b1, dack1};

    // Page registers 80h-8Fh (AT assignment).
    logic [7:0] page [16];
    logic [3:0] page1, page2;
    always_comb begin
        unique case (ch1)
            2'd0: page1 = 4'h7;  2'd1: page1 = 4'h3;
            2'd2: page1 = 4'h1;  default: page1 = 4'h2;
        endcase
        unique case (ch2)
            2'd1: page2 = 4'hB;  2'd2: page2 = 4'h9;
            default: page2 = 4'hA;
        endcase
    end
    assign dma_addr   = aen1 ? {page[page1], a1}
                        : {page[page2][7:1], a2, 1'b0};
    assign dma_memr_n = aen1 ? mr1 : mr2;
    assign dma_memw_n = aen1 ? mw1 : mw2;
    assign dma_ior_n  = aen1 ? ir1 : ir2;
    assign dma_iow_n  = aen1 ? iw1 : iw2;

    // ---- IDE bus masters ------------------------------------------
    // Function 1 50h-53h, one byte per drive (53h primary master). Bit 7
    // picks the enable method: bit 6 of the same byte, or the drive's SET
    // FEATURES command, which the chip watches go by on the task file.
    logic [1:0] drv, udma_on;
    logic [1:0] udma_cycle [2];
    logic [1:0] sf_udma [2];
    logic [7:0] sf_feat [2], sf_count [2];
    for (genvar c = 0; c < 2; c++) begin : g_udma
        // verilator lint_off UNUSEDSIGNAL
        logic [7:0] ub;                  // bit 5 (PIO-based) has no effect here
        // verilator lint_on UNUSEDSIGNAL
        assign ub = drv[c] ? cfg[8*(12'h152 - 2*c) +: 8]
                           : cfg[8*(12'h153 - 2*c) +: 8];
        assign udma_on[c]    = ub[7] ? ub[6] : sf_udma[c][drv[c]];
        assign udma_cycle[c] = ub[1:0];
        always_ff @(posedge clk) begin
            if (!rst_n) begin
                drv[c] <= 1'b0; sf_udma[c] <= 2'b00;
                sf_feat[c] <= 8'h0; sf_count[c] <= 8'h0;
            end else if (strobe && io_we && ide_cs[c] && io_addr[15:4] != 12'h03F
                         && io_addr[15:4] != 12'h037) begin
                unique case (io_addr[2:0])
                    3'd1: sf_feat[c]  <= io_wdata;
                    3'd2: sf_count[c] <= io_wdata;
                    3'd6: drv[c]      <= io_wdata[4];
                    // EFh, feature 03h: set transfer mode; 40h-47h = UDMA.
                    3'd7: if (io_wdata == 8'hEF && sf_feat[c] == 8'h03)
                              sf_udma[c][drv[c]] <= sf_count[c][7:3] == 5'b01000;
                    default: ;
                endcase
            end
        end
    end

    logic [7:0] bm_d [2];
    for (genvar c = 0; c < 2; c++) begin : g_ide
        amd645_ide_bm u_bm (
            .clk, .rst_n,
            .wr(strobe && io_we && cs_bm && io_addr[3] == c[0]),
            .addr(io_addr[2:0]), .wdata(io_wdata), .rdata(bm_d[c]),
            .drive_irq(ide_irq[c]), .irq(),
            .mem_req(ide_mem_req[c]), .mem_we(ide_mem_we[c]),
            .mem_addr(ide_mem_addr[32*c +: 32]), .mem_be(ide_mem_be[4*c +: 4]),
            .mem_wdata(ide_mem_wdata[32*c +: 32]), .mem_ack(ide_mem_ack[c]),
            .mem_rdata(ide_mem_rdata), .dmarq(ide_dmarq[c]),
            .dmack(ide_dmack[c]), .dior(bm_dior[c]), .diow(bm_diow[c]),
            .udma(udma_on[c]), .cycle(udma_cycle[c]), .iordy(ide_iordy[c]),
            .dd_i(ide_dd_i[16*c +: 16]), .dd_o(bm_dd[c])
        );
    end

    // ---- USB and power management ---------------------------------
    logic [7:0] usb_d, pm_d;
    logic         u_run, u_reset, u_idle, u_ioc, u_short, u_err, u_perr;
    logic [10:0]  u_frame;
    logic [31:12] u_base;
    amd645_usb_regs u_usb (
        .clk, .rst_n, .usb_tick, .wr(strobe && io_we && cs_usb),
        .addr(io_addr[4:0]), .wdata(io_wdata), .rdata(usb_d),
        .connected(usb_connected), .sof(usb_sof), .run(u_run),
        .hc_reset(u_reset), .frame(u_frame), .base(u_base), .ports(usb_ports),
        .set_ioc(u_ioc), .set_short(u_short), .set_error(u_err),
        .set_process(u_perr), .engine_idle(u_idle), .irq(uhci_irq)
    );
    // Function 2 command bit 2 gates bus mastering.
    amd645_uhci u_uhci (
        .clk, .rst_n, .hc_reset(u_reset), .run(u_run && cfg[8*'h204 + 2]),
        .sof(usb_sof), .frame(u_frame), .base(u_base), .ports(usb_ports),
        .set_ioc(u_ioc), .set_short(u_short), .set_error(u_err),
        .set_process(u_perr), .idle(u_idle), .mem_req(usb_mem_req),
        .mem_we(usb_mem_we), .mem_addr(usb_mem_addr), .mem_be(usb_mem_be),
        .mem_wdata(usb_mem_wdata), .mem_ack(usb_mem_ack),
        .mem_rdata(ide_mem_rdata), .usb_req, .usb_pid, .usb_dev, .usb_endp,
        .usb_toggle, .usb_len, .usb_tx_valid, .usb_tx_data, .usb_tx_ready,
        .usb_rx_valid, .usb_rx_data, .usb_rx_ready, .usb_resp_valid,
        .usb_resp
    );
    amd645_pm u_pm (
        .clk, .rst_n, .pm_tick, .timer_32bit(cfg[8*'h341 + 3]),
        .wr(strobe && io_we && cs_pm), .addr(io_addr[7:0]), .wdata(io_wdata),
        .rdata(pm_d), .pwrbtn_n, .rtc_irq_n, .bus_master, .gp_event,
        .sci(sci_int), .smi, .sleep_req, .sleep_type
    );
    assign sci = sci_int;

    // ---- miscellaneous registers and read multiplexer -------------
    logic [1:0]  port92;
    assign rom_ctl = cfg[8*'h043 +: 8];
    assign a20gate = port92[1] || (kbc_a20 && XD_STRAPS[0]);

    logic [7:0] rmux;
    always_comb begin
        rmux = 8'hFF;
        if (cs_dma1) rmux = d1;
        if (cs_dma2) rmux = d2;
        if (cs_pic1) rmux = pic1_d;
        if (cs_pic2) rmux = pic2_d;
        if (cs_pit && io_addr[1:0] != 2'b11) rmux = pit_d;
        if (cs_portb) rmux = {2'b00, pit_out[2], refresh_toggle, port61};
        if (rtc_dat) rmux = rtc_q;
        if (cs_page) rmux = page[io_addr[3:0]];
        if (cs_92) rmux = {6'h0, port92};
        if (cs_elcr) rmux = io_addr[0] ? elcr[15:8] : elcr[7:0];
        if (cs_bm) rmux = bm_d[io_addr[3]];
        if (cs_usb) rmux = usb_d;
        if (cs_pm) rmux = pm_d;
        if (cs_kbc) rmux = kbc_d;
    end

    assign io_ack = io_state == IO_ACK;
    always_ff @(posedge clk) begin
        cpu_init <= kbc_reset;
        if (!rst_n) begin
            io_state <= IO_IDLE; io_rdata <= 8'hFF; io_claim <= 1'b0;
            io_rdata_hi <= 8'hFF; pio_cnt <= 3'd0;
            port61 <= 4'h0; port92 <= 2'h0; elcr <= 16'h0; nmi_mask <= 1'b0;
            refresh_toggle <= 1'b0; out1_q <= 1'b0;
            for (int i = 0; i < 16; i++) page[i] <= 8'h00;
        end else begin
            out1_q <= pit_out[1];
            if (pit_out[1] && !out1_q) refresh_toggle <= !refresh_toggle;
            unique case (io_state)
                IO_IDLE: if (io_req) io_state <= IO_STROBE;
                IO_STROBE: begin
                    io_rdata <= io_we ? 8'hFF : rmux;
                    io_rdata_hi <= 8'hFF;
                    io_claim <= claim;
                    pio_cnt  <= PIO_CLOCKS;
                    io_state <= ide_cs != 2'b00 ? IO_PIO : IO_DONE;
                    if (io_we) begin
                        if (cs_portb) port61 <= io_wdata[3:0];
                        if (cs_page)  page[io_addr[3:0]] <= io_wdata;
                        if (cs_rtc && !io_addr[0]) nmi_mask <= io_wdata[7];
                        if (cs_92) begin
                            port92 <= io_wdata[1:0];
                            // 41h bit 5 enables the fast reset.
                            if (io_wdata[0] && !port92[0] && cfg[8*'h41 + 5])
                                cpu_init <= 1'b1;
                        end
                        // IRQ 0, 1, 2, 8 and 13 are always edge triggered.
                        if (cs_elcr) begin
                            if (io_addr[0]) elcr[15:8] <= io_wdata & 8'hDE;
                            else            elcr[7:0]  <= io_wdata & 8'hF8;
                        end
                    end
                end
                IO_PIO: begin
                    pio_cnt <= pio_cnt - 3'd1;
                    if (pio_cnt == 3'd0) begin
                        if (!io_we) begin
                            io_rdata    <= ide_cs[1] ? ide_dd_i[23:16]
                                                     : ide_dd_i[7:0];
                            io_rdata_hi <= ide_cs[1] ? ide_dd_i[31:24]
                                                     : ide_dd_i[15:8];
                        end
                        io_state <= IO_DONE;
                    end
                end
                IO_DONE: io_state <= IO_ACK;
                IO_ACK: io_state <= IO_IDLE;
                default: io_state <= IO_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
