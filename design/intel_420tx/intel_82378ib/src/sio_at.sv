// The AT-compatible blocks of the 82378IB and their byte-wide registers: two
// 8237 DMA controllers with low and high page registers, two 8259 interrupt
// controllers, the 8254 timer, ports 61h, 70h, 92h and F0h, the IRQ12/M and
// coprocessor error logic and NMI (data book 4.2-4.5, 5.7-5.9).
`default_nettype none
module sio_at (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0]  icd,          // 4Dh
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic        port92_en,    // 4Fh bit 6

    // decode of the presented address
    input  wire logic [15:0] addr,
    input  wire logic        we,
    output logic             claim,        // positively decoded by the SIO
    output logic             to_isa,       // cycle also appears on ISA
    output logic             local_rd,     // read data comes from rdata
    output logic             snoop,        // the SIO watches the ISA cycle
    // one-clock access
    input  wire logic        strobe,
    input  wire logic [7:0]  wdata,
    output logic [7:0]       rdata,

    // interrupt acknowledge
    input  wire logic        inta_start,
    output logic             inta_done,
    output logic [7:0]       inta_vector,

    output logic             refresh_req,  // counter 1
    input  wire logic        refresh_done,

    input  wire logic        pit_clk,      // 1.193 MHz square wave
    input  wire logic [15:0] irq,          // IRQ1, 3-7, 9-12, 14, 15
    input  wire logic        irq8_n,
    input  wire logic        ferr_irq13,   // FERR# or IRQ13, by 4Dh bit 5
    output logic             ignne_n,
    output logic             intr,
    output logic             nmi,
    input  wire logic        serr_n,
    input  wire logic        iochk_n,
    output logic             spkr,
    output logic             alt_a20,
    output logic             alt_rst_n,

    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0]  dreq,         // channel 4 is the cascade
    // verilator lint_on UNUSEDSIGNAL
    output logic [7:0]       dack_n,
    output logic             dma_hrq,
    input  wire logic        dma_hlda,
    input  wire logic        dma_ready,
    output logic [31:0]      dma_addr,
    output logic             dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n,
    output logic             dma_done,     // one clock per byte or word
    output logic             dma_word,     // channels 5-7
    output logic             dma_eop       // terminal count
);
    // ---- decode (Table 4-2) ----------------------------------------
    logic low;
    assign low = addr[15:8] == 8'h00;
    logic cs_dma1, cs_dma2, cs_pic1, cs_pic2, cs_pit, cs_61, cs_60, cs_70,
          cs_92, cs_f0, cs_page, cs_page_rsvd, cs_high, cs_ext;
    assign cs_dma1 = low && addr[7:4] == 4'h0;
    assign cs_dma2 = low && addr[7:5] == 3'b110 && !addr[0];
    assign cs_pic1 = low && addr[7:1] == 7'h10;                // 20h-21h
    assign cs_pic2 = low && addr[7:1] == 7'h50;                // A0h-A1h
    assign cs_pit  = low && addr[7:2] == 6'h10;                // 40h-43h
    assign cs_60   = low && addr[7:0] == 8'h60;
    assign cs_61   = low && addr[7:0] == 8'h61;
    assign cs_70   = low && addr[7:0] == 8'h70;
    assign cs_92   = low && addr[7:0] == 8'h92 && port92_en;
    assign cs_f0   = low && addr[7:0] == 8'hF0;
    // 90h-9Fh alias 80h-8Fh except at 92h (data book table 5-14).
    assign cs_page = low && addr[7:5] == 3'b100 && addr[7:0] != 8'h92;
    function automatic logic page_named(input logic [3:0] i);
        unique case (i)
            4'h1, 4'h2, 4'h3, 4'h7, 4'h9, 4'hA, 4'hB, 4'hF: page_named = 1'b1;
            default: page_named = 1'b0;
        endcase
    endfunction
    assign cs_page_rsvd = cs_page && !page_named(addr[3:0]);
    assign cs_high = addr[15:4] == 12'h048 && addr[3:0] != 4'hF
                     && page_named(addr[3:0]);
    // Extended mode registers: claimed, not implemented.
    assign cs_ext  = addr == 16'h040B || addr == 16'h04D6;

    assign claim = cs_dma1 || cs_dma2 || cs_pic1 || cs_pic2 || cs_pit || cs_61
                   || cs_page || cs_high || cs_ext;
    // Writes to the reserved page locations also reach ISA (POST codes).
    assign to_isa   = !claim || (cs_page_rsvd && we);
    // ASSUMPTION A10: a port 92h read returns the SIO's bits although the
    // cycle also runs on ISA.
    assign local_rd = claim || cs_92;
    assign snoop    = cs_60 || cs_70 || cs_92 || cs_f0;

    logic wr, rd;
    assign wr = strobe && we;
    assign rd = strobe && !we;

    // ---- interrupts ------------------------------------------------
    logic       irq12_latch, irq12_q, ferr_latch, ferr_q;
    logic       cop;
    assign cop = icd[5];
    // verilator lint_off UNUSEDSIGNAL
    logic [15:0] lines;                     // bit 2 is the slave cascade
    // verilator lint_on UNUSEDSIGNAL
    logic [2:0]  pit_out;
    always_comb begin
        lines     = irq;
        lines[0]  = pit_out[0];
        lines[2]  = 1'b0;                       // replaced by the slave
        lines[8]  = !irq8_n;
        lines[12] = icd[4] ? irq12_latch : irq[12];
        lines[13] = cop ? ferr_latch : ferr_irq13;
    end

    logic       int1, int2, inta_n;
    logic [2:0] cas_o, cas_oe;
    logic [7:0] pic1_d, pic2_d;
    logic       pic1_oe, pic2_oe;
    intel_8259 u_pic1 (
        .clk, .rst_n, .cs_n(!(strobe && cs_pic1)), .rd_n(!rd), .wr_n(!wr),
        .a0(addr[0]), .data_i(wdata), .data_o(pic1_d), .data_oe(pic1_oe),
        .ir({lines[7:3], int2, lines[1:0]}), .level_i(8'h00), .int_o(int1), .inta_n,
        .cas_i(3'b000), .cas_o, .cas_oe, .sp_n_i(1'b1), .en_n_o(), .en_n_oe()
    );
    intel_8259 u_pic2 (
        .clk, .rst_n, .cs_n(!(strobe && cs_pic2)), .rd_n(!rd), .wr_n(!wr),
        .a0(addr[0]), .data_i(wdata), .data_o(pic2_d), .data_oe(pic2_oe),
        .ir(lines[15:8]), .level_i(8'h00), .int_o(int2), .inta_n,
        .cas_i(cas_o & cas_oe), .cas_o(), .cas_oe(), .sp_n_i(1'b0),
        .en_n_o(), .en_n_oe()
    );
    assign intr = int1;

    // One PCI acknowledge becomes two INTA pulses (5.8).
    logic [2:0] inta_cnt;
    assign inta_n = !(inta_cnt == 3'd1 || inta_cnt == 3'd2
                      || inta_cnt == 3'd5 || inta_cnt == 3'd6);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            inta_cnt <= 3'd0; inta_done <= 1'b0; inta_vector <= 8'h00;
        end else begin
            inta_done <= inta_cnt == 3'd7;
            if (inta_cnt == 3'd0) begin
                if (inta_start && !inta_done) inta_cnt <= 3'd1;
            end else
                inta_cnt <= inta_cnt + 3'd1;
            if (inta_cnt == 3'd6)
                inta_vector <= pic2_oe ? pic2_d : (pic1_oe ? pic1_d : 8'hFF);
        end
    end

    // ---- timer, ports 61h, 70h, 92h, F0h, NMI -----------------------
    logic [3:0] port61;
    logic       refresh_toggle, out1_q, nmi_off, serr_latch, iochk_latch;
    logic [7:0] pit_d;
    intel_8253_8254 u_pit (
        .clk, .rst_n, .cs_n(!(strobe && cs_pit)), .rd_n(!rd), .wr_n(!wr),
        .addr(addr[1:0]), .data_i(wdata), .data_o(pit_d), .data_oe(),
        .counter_clk_i({3{pit_clk}}), .gate_i({port61[0], 2'b11}),
        .out_o(pit_out)
    );
    assign spkr = pit_out[2] && port61[1];
    assign refresh_req = pit_out[1] && !out1_q;
    assign nmi  = (serr_latch || iochk_latch) && !nmi_off;

    logic [1:0] port92;
    logic [4:0] rst_cnt;                        // ALT_RST#: 4 SYSCLKs
    assign alt_a20   = port92[1];
    assign alt_rst_n = rst_cnt == 5'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            port61 <= 4'h0; port92 <= 2'b00; nmi_off <= 1'b1;
            refresh_toggle <= 1'b0; out1_q <= 1'b1;   // no edge from reset rst_cnt <= 5'd0;
            serr_latch <= 1'b0; iochk_latch <= 1'b0; irq12_latch <= 1'b0;
            irq12_q <= 1'b0; ferr_latch <= 1'b0; ferr_q <= 1'b0;
            ignne_n <= 1'b1;
        end else begin
            out1_q <= pit_out[1];
            if (refresh_done) refresh_toggle <= !refresh_toggle;
            if (rst_cnt != 5'd0) rst_cnt <= rst_cnt - 5'd1;
            if (wr && cs_61) port61 <= wdata[3:0];
            if (wr && cs_70) nmi_off <= wdata[7];
            if (wr && cs_92) begin
                port92 <= wdata[1:0];
                if (wdata[0] && !port92[0])
                    rst_cnt <= icd[2:0] == 3'b001 ? 5'd12 : 5'd16;
            end
            // Setting 61h bit 2 or 3 clears and holds off that source.
            if (port61[2])    serr_latch <= 1'b0;
            else if (!serr_n) serr_latch <= 1'b1;
            if (port61[3])     iochk_latch <= 1'b0;
            else if (!iochk_n) iochk_latch <= 1'b1;
            // mouse interrupt: held until port 60h is read
            irq12_q <= irq[12];
            if (!icd[4] || (rd && cs_60)) irq12_latch <= 1'b0;
            else if (irq[12] && !irq12_q) irq12_latch <= 1'b1;
            // coprocessor error: IRQ13 until F0h is written
            ferr_q <= !ferr_irq13;
            if (!cop || (wr && cs_f0)) ferr_latch <= 1'b0;
            else if (!ferr_irq13 && !ferr_q) ferr_latch <= 1'b1;
            if (!cop || ferr_irq13) ignne_n <= 1'b1;
            else if (wr && cs_f0)   ignne_n <= 1'b0;
        end
    end

    // ---- DMA ---------------------------------------------------------
    logic [3:0]  dack1, dack2;
    logic        hrq1, hrq2, aen1;
    logic [15:0] a1, a2;
    logic [7:0]  d1, d2;
    logic        mr1, mw1, ir1, iw1, mr2, mw2, ir2, iw2;
    logic [1:0]  ch1, ch2;
    logic        tv1, tv2;
    logic        eop1_n, eop2_n;
    assign dma_eop = !eop1_n || !eop2_n;
    intel_8237 #(.MASK_READ(1'b1)) u_dma1 (
        .clk, .rst_n, .cs_n(!(strobe && cs_dma1)), .ior_n(!rd), .iow_n(!wr),
        .reg_addr(addr[3:0]), .data_i(wdata), .data_o(d1), .data_oe(),
        .dreq(dreq[3:0]), .dack(dack1), .hrq(hrq1), .hlda(!dack2[0]),
        .ready(dma_ready), .eop_n(1'b1), .eop_out_n(eop1_n), .dma_addr(a1),
        .addr_oe(), .adstb(), .aen(aen1), .memr_n(mr1), .memw_n(mw1),
        .dma_ior_n(ir1), .dma_iow_n(iw1), .transfer_valid(tv1),
        .transfer_channel(ch1)
    );
    intel_8237 #(.MASK_READ(1'b1)) u_dma2 (
        .clk, .rst_n, .cs_n(!(strobe && cs_dma2)), .ior_n(!rd), .iow_n(!wr),
        .reg_addr(addr[4:1]), .data_i(wdata), .data_o(d2), .data_oe(),
        .dreq({dreq[7:5], hrq1}), .dack(dack2), .hrq(hrq2), .hlda(dma_hlda),
        .ready(dma_ready), .eop_n(1'b1), .eop_out_n(eop2_n), .dma_addr(a2),
        .addr_oe(), .adstb(), .aen(), .memr_n(mr2), .memw_n(mw2),
        .dma_ior_n(ir2), .dma_iow_n(iw2), .transfer_valid(tv2),
        .transfer_channel(ch2)
    );
    assign dma_hrq    = hrq2;
    assign dack_n     = {dack2[3:1], 1'b1, dack1};
    assign dma_done   = aen1 ? tv1 : tv2;
    assign dma_word   = !aen1;
    assign dma_memr_n = aen1 ? mr1 : mr2;
    assign dma_memw_n = aen1 ? mw1 : mw2;
    assign dma_ior_n  = aen1 ? ir1 : ir2;
    assign dma_iow_n  = aen1 ? iw1 : iw2;

    // Low page 81h-8Bh, high page 481h-48Bh, indexed by the low address nibble.
    logic [7:0] page [16];
    logic [7:0] high [16];
    function automatic logic [3:0] page_of(input logic [2:0] channel);
        unique case (channel)
            3'd0: page_of = 4'h7;  3'd1: page_of = 4'h3;
            3'd2: page_of = 4'h1;  3'd3: page_of = 4'h2;
            3'd4: page_of = 4'hF;  3'd5: page_of = 4'hB;
            3'd6: page_of = 4'h9;  default: page_of = 4'hA;
        endcase
    endfunction
    logic [3:0] p1, p2;
    assign p1 = page_of({1'b0, ch1});
    assign p2 = page_of({1'b1, ch2});
    // ASSUMPTION A8: the high page is concatenated; the 32-bit carry of the
    // extended mode is not modelled.
    assign dma_addr = aen1 ? {high[p1], page[p1], a1}
                           : {high[p2], page[p2][7:1], a2, 1'b0};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < 16; i++) begin
                page[i] <= 8'h00; high[i] <= 8'h00;
            end
        end else if (wr) begin
            if (cs_page) page[addr[3:0]] <= wdata;
            if (cs_high) high[addr[3:0]] <= wdata;
            // Writing the low page or the address register clears the high
            // page; so does Master Clear (4.2.6, 4.2.13).
            if (cs_page) high[addr[3:0]] <= 8'h00;
            if (cs_dma1 && !addr[3] && !addr[0])
                high[page_of({1'b0, addr[2:1]})] <= 8'h00;
            if (cs_dma2 && !addr[4] && !addr[1])
                high[page_of({1'b1, addr[3:2]})] <= 8'h00;
            for (int c = 0; c < 4; c++) begin
                if (cs_dma1 && addr[3:0] == 4'hD)
                    high[page_of(3'(c))] <= 8'h00;
                if (cs_dma2 && addr[4:1] == 4'hD)
                    high[page_of(3'(4 + c))] <= 8'h00;
            end
        end
    end

    // ---- read data ----------------------------------------------------
    always_comb begin
        rdata = 8'h00;
        if (cs_dma1) rdata = d1;
        if (cs_dma2) rdata = d2;
        if (cs_pic1) rdata = pic1_d;
        if (cs_pic2) rdata = pic2_d;
        if (cs_pit)  rdata = addr[1:0] == 2'b11 ? 8'hFF : pit_d;
        if (cs_61)   rdata = {serr_latch, iochk_latch, pit_out[2],
                              refresh_toggle, port61};
        if (cs_page) rdata = page[addr[3:0]];
        if (cs_high) rdata = high[addr[3:0]];
        if (cs_92)   rdata = {2'b00, 1'b1, 2'b00, 1'b1, port92};
    end
endmodule
`default_nettype wire
