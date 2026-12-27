// AdLib Music Synthesizer Card (1987) — 8-bit ISA OPL2 sound card.
//
// Integrates the Yamaha YM3812 (OPL2) FM synthesizer with 10-bit ISA I/O
// address decode (388h-389h, AEN=0), ISA OSC (14.31818 MHz) / 4 clock-enable
// divider (3.579545 MHz), RESET DRV bridge, and YM3014B DAC digital outputs.
//
// ASSUMPTION A1: YM3812 IRQ# is unconnected to ISA IRQ lines on the 1987 AdLib
// card; ym_irq_n_o is exposed for board/bench observation only.
// ASSUMPTION A2: 10-bit I/O decode A[9:1] == 9'h1C4 (388h/389h) with AEN == 0.
// ASSUMPTION A3: 2-bit divider divides 14.31818 MHz osc_ce_i by 4.
// ASSUMPTION A4: ISA IOW# writes commit on the falling edge of qualified write.
module adlib_msc (
    input  logic        clk,
    input  logic        rst_n,
    // ISA slot interface (matches ibm_ega / ibm_vga conventions)
    input  logic        reset_drv_i,
    input  logic [19:0] a_i,
    input  logic [7:0]  d_i,
    output logic [7:0]  d_o,
    output logic        d_oe_o,
    input  logic        ior_n_i,
    input  logic        iow_n_i,
    input  logic        aen_i,
    // ISA 14.31818 MHz OSC clock enable
    input  logic        osc_ce_i,
    // Digital audio & YM3014B companion DAC outputs
    output logic signed [15:0] sample_o,
    output logic               sample_valid_o,
    output logic [9:0]         dac_mant_o,
    output logic [2:0]         dac_exp_o,
    output logic               dac_mo_o,
    output logic               dac_sh_o,
    output logic               dac_sy_o,
    // Board-level YM3812 IRQ# observation (unconnected to ISA bus)
    output logic               ym_irq_n_o
);
    // 10-bit ISA I/O decode: 0x388..0x389 when AEN == 0
    logic addr_hit;
    assign addr_hit = !aen_i && (a_i[9:1] == 9'h1C4);

    // Unused upper ISA address bits (10-bit I/O decode only)
    logic _unused_addr;
    assign _unused_addr = &{1'b0, a_i[19:10]};

    // ISA OSC (14.31818 MHz) / 4 -> 3.579545 MHz YM3812 master clock enable
    logic [1:0] osc_div;
    logic       ym_osc_ce;

    always_ff @(posedge clk) begin
        if (!rst_n || reset_drv_i) begin
            osc_div <= 2'd0;
        end else if (osc_ce_i) begin
            osc_div <= osc_div + 2'd1;
        end
    end

    assign ym_osc_ce = osc_ce_i && (osc_div == 2'd3);

    // Edge-qualify ISA write strobe so multi-cycle ISA IOW# commits once
    logic wr_active, wr_active_q;
    assign wr_active = addr_hit && !iow_n_i;

    always_ff @(posedge clk) begin
        if (!rst_n || reset_drv_i) begin
            wr_active_q <= 1'b0;
        end else begin
            wr_active_q <= wr_active;
        end
    end

    logic ym_wr_n;
    assign ym_wr_n = !(wr_active && !wr_active_q);

    logic ym_cs_n;
    assign ym_cs_n = !addr_hit;

    yamaha_ym3812 u_ym3812 (
        .clk            (clk),
        .rst_n          (rst_n),
        .osc_ce_i       (ym_osc_ce),
        .ic_n_i         (!reset_drv_i),
        .cs_n_i         (ym_cs_n),
        .rd_n_i         (ior_n_i),
        .wr_n_i         (ym_wr_n),
        .a0_i           (a_i[0]),
        .d_i            (d_i),
        .d_o            (d_o),
        .d_oe_o         (d_oe_o),
        .irq_n_o        (ym_irq_n_o),
        .sample_o       (sample_o),
        .sample_valid_o (sample_valid_o),
        .dac_mant_o     (dac_mant_o),
        .dac_exp_o      (dac_exp_o),
        .dac_mo_o       (dac_mo_o),
        .dac_sh_o       (dac_sh_o),
        .dac_sy_o       (dac_sy_o)
    );

`ifdef FORMAL
    logic f_past_valid_card;
    initial f_past_valid_card = 1'b0;

    always_ff @(posedge clk) begin
        f_past_valid_card <= 1'b1;
    end

    always_comb begin
        if (!f_past_valid_card) begin
            assume(!rst_n);
        end else begin
            assume(rst_n);
        end
    end

    always_comb begin
        assert(d_oe_o == (!aen_i && (a_i[9:1] == 9'h1C4) && !ior_n_i));
        if (aen_i) begin
            assert(d_oe_o == 1'b0);
            assert(ym_cs_n == 1'b1);
        end
        if (!osc_ce_i) begin
            assert(ym_osc_ce == 1'b0);
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid_card) begin
            if (!$past(rst_n) || $past(reset_drv_i)) begin
                assert(ym_irq_n_o == 1'b1);
                assert(sample_valid_o == 1'b0);
                assert(osc_div == 2'd0);
            end

            cover(d_oe_o && (a_i[9:0] == 10'h388));
            cover(!ym_wr_n && (a_i[9:0] == 10'h389));
            cover(ym_osc_ce);
        end
    end
`endif
endmodule
