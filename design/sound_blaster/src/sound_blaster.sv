// Creative Sound Blaster Family ISA Sound Card (SB 1.0+C/MS, 2.0, Pro 2, 16).
//
// Parameterized by CARD_MODE:
//   0 = Sound Blaster 1.0 + C/MS (YM3812 OPL2 + DSP v1.05 + Dual Philips SAA1099)
//   1 = Sound Blaster 2.0        (YM3812 OPL2 + DSP v2.01 auto-init DMA)
//   2 = Sound Blaster Pro 2      (YMF262 OPL3 + CT1345 Mixer + DSP v3.02)
//   3 = Sound Blaster 16         (YMF262 OPL3 + CT1745 Mixer + DSP v4.05 8/16-bit DMA)
module sound_blaster #(
    parameter int           CARD_MODE = 3,
    parameter logic [9:0]   BASE_ADDR = 10'h220
) (
    input  logic               clk,
    input  logic               rst_n,
    // ISA slot interface
    input  logic               reset_drv_i,
    input  logic [19:0]        a_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    output logic               d_oe_o,
    input  logic               ior_n_i,
    input  logic               iow_n_i,
    input  logic               aen_i,
    input  logic               osc_ce_i,       // 14.31818 MHz ISA OSC enable
    // ISA DMA & IRQ
    output logic               dreq8_o,
    input  logic               dack8_n_i,
    input  logic               dma_wr_i,       // DMA write strobe pulse
    output logic               dreq16_o,
    input  logic               dack16_n_i,
    input  logic [15:0]        dma_d16_i,
    output logic               irq_o,
    // Mixed stereo 16-bit signed PCM output
    output logic signed [15:0] sample_l_o,
    output logic signed [15:0] sample_r_o,
    output logic               sample_valid_o
);
    localparam logic [7:0] VER_MAJ = (CARD_MODE == 0) ? 8'd1 :
                                     (CARD_MODE == 1) ? 8'd2 :
                                     (CARD_MODE == 2) ? 8'd3 : 8'd4;
    localparam logic [7:0] VER_MIN = (CARD_MODE == 0) ? 8'd5 :
                                     (CARD_MODE == 1) ? 8'd1 :
                                     (CARD_MODE == 2) ? 8'd2 : 8'd5;
    localparam logic       HAS_OPL3  = (CARD_MODE >= 2);
    localparam logic       HAS_MIXER = (CARD_MODE >= 2);
    localparam logic       IS_CT1745 = (CARD_MODE == 3);
    localparam logic       HAS_CMS   = (CARD_MODE == 0);

    // Unused upper address bits sink
    logic _unused_sb;
    assign _unused_sb = &{1'b0, a_i[19:10]};

    // ISA I/O decode
    logic base_hit, adlib_hit;
    logic [3:0] off;
    assign base_hit  = !aen_i && (a_i[9:4] == BASE_ADDR[9:4]);
    assign adlib_hit = !aen_i && (HAS_OPL3 ? (a_i[9:2] == 8'hE2) : (a_i[9:1] == 9'h1C4));
    assign off       = a_i[3:0];

    // Edge detect ISA read & write strobes
    logic rd_act, rd_act_q, wr_act, wr_act_q;
    assign rd_act = (base_hit || adlib_hit) && !ior_n_i;
    assign wr_act = (base_hit || adlib_hit) && !iow_n_i;

    always_ff @(posedge clk) begin
        if (!rst_n || reset_drv_i) begin
            rd_act_q <= 1'b0;
            wr_act_q <= 1'b0;
        end else begin
            rd_act_q <= rd_act;
            wr_act_q <= wr_act;
        end
    end

    logic rd_edge, wr_edge;
    assign rd_edge = rd_act && !rd_act_q;
    assign wr_edge = wr_act && !wr_act_q;

    // Sub-clocks from 14.31818 MHz OSC
    logic [1:0] osc_div;
    always_ff @(posedge clk) begin
        if (!rst_n || reset_drv_i) osc_div <= 2'd0;
        else if (osc_ce_i)         osc_div <= osc_div + 2'd1;
    end
    logic clk_opl2_ce, clk_cms_ce;
    assign clk_opl2_ce = osc_ce_i && (osc_div == 2'd3); // 3.579545 MHz
    assign clk_cms_ce  = osc_ce_i && osc_div[0];        // 7.15909 MHz

    // ---- DSP instance ----
    logic       dsp_cs;
    logic [7:0] dsp_do;
    logic       dsp_irq8, dsp_irq16, speaker_on;
    logic signed [15:0] pcm_l, pcm_r;

    assign dsp_cs = base_hit && (off == 4'h6 || off == 4'hA || off == 4'hC || off == 4'hE || (IS_CT1745 && off == 4'hF));
    assign irq_o  = dsp_irq8 || dsp_irq16;

    sb_dsp #(
        .DSP_VER_MAJ(VER_MAJ),
        .DSP_VER_MIN(VER_MIN)
    ) u_dsp (
        .clk           (clk),
        .rst_n         (rst_n && !reset_drv_i),
        .osc_ce_i      (osc_ce_i),
        .cs_i          (dsp_cs),
        .rd_edge_i     (rd_edge),
        .wr_edge_i     (wr_edge),
        .reg_off_i     (off),
        .d_i           (d_i),
        .d_o           (dsp_do),
        .dreq8_o       (dreq8_o),
        .dack8_n_i     (dack8_n_i),
        .dma_wr_edge_i (dma_wr_i),
        .dma_d8_i      (d_i),
        .dreq16_o      (dreq16_o),
        .dack16_n_i    (dack16_n_i),
        .dma_d16_i     (dma_d16_i),
        .irq8_o        (dsp_irq8),
        .irq16_o       (dsp_irq16),
        .pcm_l_o       (pcm_l),
        .pcm_r_o       (pcm_r),
        .speaker_on_o  (speaker_on)
    );

    // ---- FM Synthesizer (OPL2 for SB 1.0/2.0, OPL3 for SB Pro 2/16) ----
    logic               fm_cs;
    logic [1:0]         fm_a;
    logic [7:0]         fm_do;
    logic signed [15:0] fm_l, fm_r;
    logic               fm_valid;

    generate
        if (HAS_OPL3) begin : g_opl3
            logic fm_oe_unused, fm_irq_unused;
            logic [9:0] ml_u, mr_u;
            logic [2:0] el_u, er_u;
            logic _unused_opl3;
            assign _unused_opl3 = &{1'b0, fm_oe_unused, fm_irq_unused, ml_u, mr_u, el_u, er_u, clk_opl2_ce};

            assign fm_cs = adlib_hit || (base_hit && (off <= 4'h3 || off == 4'h8 || off == 4'h9));
            assign fm_a  = (base_hit && (off == 4'h8 || off == 4'h9)) ? {1'b0, off[0]} : a_i[1:0];

            yamaha_ymf262 u_opl3 (
                .clk            (clk),
                .rst_n          (rst_n),
                .osc_ce_i       (osc_ce_i),
                .ic_n_i         (!reset_drv_i),
                .cs_n_i         (!fm_cs),
                .rd_n_i         (ior_n_i),
                .wr_n_i         (!(fm_cs && wr_edge)),
                .a_i            (fm_a),
                .d_i            (d_i),
                .d_o            (fm_do),
                .d_oe_o         (fm_oe_unused),
                .irq_n_o        (fm_irq_unused),
                .sample_l_o     (fm_l),
                .sample_r_o     (fm_r),
                .sample_valid_o (fm_valid),
                .dac_mant_l_o   (ml_u),
                .dac_exp_l_o    (el_u),
                .dac_mant_r_o   (mr_u),
                .dac_exp_r_o    (er_u)
            );
        end else begin : g_opl2
            logic fm_oe_unused, fm_irq_unused, mo_u, sh_u, sy_u;
            logic [9:0] m_u;
            logic [2:0] e_u;
            logic signed [15:0] fm_mono;
            logic _unused_opl2;
            assign _unused_opl2 = &{1'b0, fm_oe_unused, fm_irq_unused, mo_u, sh_u, sy_u, m_u, e_u, fm_a};

            assign fm_cs = adlib_hit || (base_hit && (off == 4'h8 || off == 4'h9));
            assign fm_a  = {1'b0, a_i[0]};
            assign fm_l  = fm_mono;
            assign fm_r  = fm_mono;

            yamaha_ym3812 u_opl2 (
                .clk            (clk),
                .rst_n          (rst_n),
                .osc_ce_i       (clk_opl2_ce),
                .ic_n_i         (!reset_drv_i),
                .cs_n_i         (!fm_cs),
                .rd_n_i         (ior_n_i),
                .wr_n_i         (!(fm_cs && wr_edge)),
                .a0_i           (a_i[0]),
                .d_i            (d_i),
                .d_o            (fm_do),
                .d_oe_o         (fm_oe_unused),
                .irq_n_o        (fm_irq_unused),
                .sample_o       (fm_mono),
                .sample_valid_o (fm_valid),
                .dac_mant_o     (m_u),
                .dac_exp_o      (e_u),
                .dac_mo_o       (mo_u),
                .dac_sh_o       (sh_u),
                .dac_sy_o       (sy_u)
            );
        end
    endgenerate

    // ---- Optional Dual Philips SAA1099 (C/MS on SB 1.0) ----
    logic signed [15:0] cms_l, cms_r;
    generate
        if (HAS_CMS) begin : g_cms
            logic signed [15:0] c0_l, c0_r, c1_l, c1_r;
            logic dt0_u, dt1_u, v0_u, v1_u, _unused_cms;
            assign _unused_cms = &{1'b0, dt0_u, dt1_u, v0_u, v1_u};

            philips_saa1099 u_saa0 (
                .clk            (clk),
                .rst_n          (rst_n && !reset_drv_i),
                .osc_ce_i       (clk_cms_ce),
                .cs_n_i         (!(base_hit && (off == 4'h0 || off == 4'h1))),
                .wr_n_i         (!wr_edge),
                .a0_i           (off[0]),
                .d_i            (d_i),
                .dtack_n_o      (dt0_u),
                .sample_l_o     (c0_l),
                .sample_r_o     (c0_r),
                .sample_valid_o (v0_u)
            );

            philips_saa1099 u_saa1 (
                .clk            (clk),
                .rst_n          (rst_n && !reset_drv_i),
                .osc_ce_i       (clk_cms_ce),
                .cs_n_i         (!(base_hit && (off == 4'h2 || off == 4'h3))),
                .wr_n_i         (!wr_edge),
                .a0_i           (off[0]),
                .d_i            (d_i),
                .dtack_n_o      (dt1_u),
                .sample_l_o     (c1_l),
                .sample_r_o     (c1_r),
                .sample_valid_o (v1_u)
            );

            assign cms_l = (c0_l >>> 1) + (c1_l >>> 1);
            assign cms_r = (c0_r >>> 1) + (c1_r >>> 1);
        end else begin : g_nocms
            logic _unused_nocms;
            assign _unused_nocms = &{1'b0, clk_cms_ce};
            assign cms_l = 16'sd0;
            assign cms_r = 16'sd0;
        end
    endgenerate

    // ---- Mixer (CT1345 / CT1745) ----
    logic       mix_cs, sbpro_stereo_u;
    logic [7:0] mix_do;
    assign mix_cs = HAS_MIXER && base_hit && (off == 4'h4 || off == 4'h5);

    logic _unused_mix;
    assign _unused_mix = &{1'b0, sbpro_stereo_u, speaker_on};

    sb_mixer #(
        .IS_CT1745(IS_CT1745)
    ) u_mixer (
        .clk            (clk),
        .rst_n          (rst_n && !reset_drv_i),
        .wr_addr_i      (mix_cs && (off == 4'h4) && wr_edge),
        .wr_data_i      (mix_cs && (off == 4'h5) && wr_edge),
        .d_i            (d_i),
        .d_o            (mix_do),
        .irq8_i         (dsp_irq8),
        .irq16_i        (dsp_irq16),
        .sbpro_stereo_o (sbpro_stereo_u),
        .fm_l_i         (fm_l),
        .fm_r_i         (fm_r),
        .pcm_l_i        (pcm_l),
        .pcm_r_i        (pcm_r),
        .cms_l_i        (cms_l),
        .cms_r_i        (cms_r),
        .mix_l_o        (sample_l_o),
        .mix_r_o        (sample_r_o)
    );

    assign sample_valid_o = fm_valid;

    // ---- ISA Data Bus Read Mux ----
    always_comb begin
        d_oe_o = 1'b0;
        d_o    = 8'hFF;
        if (!ior_n_i) begin
            if (dsp_cs) begin
                d_oe_o = 1'b1;
                d_o    = dsp_do;
            end else if (mix_cs && off == 4'h5) begin
                d_oe_o = 1'b1;
                d_o    = mix_do;
            end else if (fm_cs) begin
                d_oe_o = 1'b1;
                d_o    = fm_do;
            end
        end
    end

`ifdef FORMAL
    logic f_past_valid_sb;
    initial f_past_valid_sb = 1'b0;
    always_ff @(posedge clk) f_past_valid_sb <= 1'b1;
    always_comb begin
        if (!f_past_valid_sb) assume(!rst_n);
        else                  assume(rst_n);
        if (aen_i) begin
            assert(d_oe_o == 1'b0);
        end
    end
    always_ff @(posedge clk) begin
        if (f_past_valid_sb) begin
            if (!$past(rst_n) || $past(reset_drv_i)) begin
                assert(irq_o == 1'b0);
                assert(dreq8_o == 1'b0);
                assert(dreq16_o == 1'b0);
            end
            cover(dsp_cs && wr_edge);
            cover(d_oe_o && dsp_cs);
            cover(irq_o);
        end
    end
`endif
endmodule
