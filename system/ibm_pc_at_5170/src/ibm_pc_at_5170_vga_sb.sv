// IBM PC AT 5170 with IBM VGA and Creative Sound Blaster 16 (OPL3 + AdLib
// 388h/389h mirror + DSP + CT1745 Mixer) plugged into the AT ISA I/O channel.
module ibm_pc_at_5170_vga_sb #(
    parameter KBC_ROM_FILE = "",
    parameter RTC_NVRAM_FILE = "",
    parameter VGA_ROM_FILE = "",
    parameter int CARD_MODE = 3,
    parameter int unsigned CPU_HZ = 6_000_000,
    parameter int unsigned VID_CLK_HZ = 48_000_000,
    parameter int unsigned OSC25_HZ = 25_175_000,
    parameter int unsigned OSC28_HZ = 28_322_000,
    parameter int unsigned OSC14_HZ = 14_318_180
) (
    input  logic               clk_i, clk_2x_i, vid_clk_i, reset_i, ready_n_i,
    input  logic               dma_clk_n_i, hold_permit_i, refresh_ready_i,
    input  logic [2:0]         timer_clk_i,
    input  logic [15:0]        mem_rdata_i,
    input  logic               kbd_unlocked_i, display_mono_i, mfg_jumper_i, ram_512k_i,
    input  logic               kbd_clk_i, kbd_data_i,
    input  logic [15:0]        chan_irq_i,
    output logic               kbd_clk_o, kbd_data_o,
    output logic [23:0]        address_o,
    output logic [15:0]        data_o,
    output logic               data_oe_o, address_oe_o, bhe_n_o,
    output logic               io_cycle_o, fetch_cycle_o,
    output logic [1:0]         completed_bytes_o,
    output logic               hlda_o, cycle_active_o, protocol_error_o,
    output logic               halted_o, shutdown_o, fault_o,
    output logic               refresh_o, refresh_ras_trigger_o,
    output logic               refresh_memr_n_o, refresh_memr_oe_o,
    output logic               io_unclaimed_o, io_read_undriven_o,
    output logic [15:0]        io_port_o,
    output logic [7:0]         post_code_o,
    output logic               a20_gate_o, rc_n_o, kbc_obf_o, cpu_reset_o, kbc_illegal_o,
    output logic               nmi_enable_o, irq8_o, intr_o, inta_cycle_o,
    output logic               dma_mem_o, dma_mem_write_o,
    output logic [1:0]         fd_select_o, fd_motor_o,
    output logic               fd_step_o, fd_direction_o, fd_head_o,
    output logic [1:0]         fd_rate_o,
    input  logic               fd_track0_i, fd_write_protect_i, fd_change_i,
    output logic               fd_active_o, fd_write_o, fd_format_o, fd_mfm_o,
    input  logic               fd_index_i, fd_header_i,
    input  logic [7:0]         fd_c_i, fd_h_i, fd_r_i, fd_n_i,
    input  logic               fd_byte_valid_i,
    input  logic [7:0]         fd_byte_i,
    input  logic               fd_end_i, fd_slot_i,
    output logic               fd_sector_begin_o, fd_sector_end_o, fd_tx_valid_o,
    output logic [7:0]         fd_tx_byte_o, fd_sector_r_o,
    output logic               chan_sel_o,
    output logic               chan_driven_o,
    // VGA display connector
    output logic               pix_en_o,
    output logic [5:0]         r_o, g_o, b_o,
    output logic               hsync_o, vsync_o, blank_o, de_o,
    // Fixed-disk decoded-sector media interface (at_fixed_disk).
    input  logic [1:0]         hd_present_i = 2'b00,
    input  logic [1:0]         hd_ro_i = 2'b00,
    input  logic [10:0]        hd0_cyls_i = 11'd0, hd1_cyls_i = 11'd0,
    input  logic [4:0]         hd0_heads_i = 5'd0, hd1_heads_i = 5'd0,
    input  logic [7:0]         hd0_spt_i = 8'd0,   hd1_spt_i = 8'd0,
    output logic               hd_media_rd_o, hd_media_wr_o, hd_media_drive_o,
    output logic [23:0]        hd_media_lba_o,
    output logic [8:0]         hd_media_byte_o,
    output logic [7:0]         hd_media_wdata_o,
    input  logic [7:0]         hd_media_rdata_i = 8'h00,
    input  logic               hd_media_err_i = 1'b0,
    // Sound Blaster / AdLib stereo 16-bit PCM audio output (~49,716 Hz)
    output logic signed [15:0] audio_l_o,
    output logic signed [15:0] audio_r_o,
    output logic               audio_valid_o
);
    logic [19:0] sa;
    logic [7:0]  sd_out, card_d, snd_d;
    logic        card_d_oe, snd_d_oe, smemr_n, smemw_n, ior_n, iow_n;
    logic        card_irq2, card_irq2_oe, snd_irq;
    logic        snd_dreq8_u, snd_dreq16_u;
    logic [15:0] chan_irq_merged;

    assign chan_irq_merged = chan_irq_i | {10'd0, snd_irq, 5'd0}; // Sound Blaster on ISA IRQ 5

    logic _unused_sb_dma;
    assign _unused_sb_dma = &{1'b0, snd_dreq8_u, snd_dreq16_u};

    /* verilator lint_off PINMISSING */
    at_system_unit #(
        .KBC_ROM_FILE(KBC_ROM_FILE), .RTC_NVRAM_FILE(RTC_NVRAM_FILE), .CPU_HZ(CPU_HZ)
    ) unit (
        .clk_i, .clk_2x_i, .reset_i, .ready_n_i,
        .dma_clk_n_i, .hold_permit_i, .refresh_ready_i, .timer_clk_i, .mem_rdata_i,
        .kbd_unlocked_i, .display_mono_i, .mfg_jumper_i, .ram_512k_i, .kbd_clk_i, .kbd_data_i,
        .chan_irq_i(chan_irq_merged),
        .kbd_clk_o, .kbd_data_o, .address_o, .data_o, .data_oe_o, .address_oe_o, .bhe_n_o,
        .io_cycle_o, .fetch_cycle_o, .completed_bytes_o, .hlda_o, .cycle_active_o,
        .protocol_error_o, .halted_o, .shutdown_o, .fault_o, .refresh_o,
        .refresh_ras_trigger_o, .refresh_memr_n_o, .refresh_memr_oe_o,
        .io_unclaimed_o, .io_read_undriven_o, .io_port_o, .post_code_o,
        .a20_gate_o, .rc_n_o, .kbc_obf_o, .cpu_reset_o, .kbc_illegal_o,
        .nmi_enable_o, .irq8_o, .intr_o, .inta_cycle_o, .dma_mem_o, .dma_mem_write_o,
        .chan_sel_o, .chan_driven_o,
        .sa_o(sa), .sd_o(sd_out),
        .vid_d_i(snd_d_oe ? snd_d : card_d),
        .vid_d_oe_i(card_d_oe || snd_d_oe),
        .smemr_n_o(smemr_n), .smemw_n_o(smemw_n), .ior_n_o(ior_n), .iow_n_o(iow_n),
        .vid_irq2_i(card_irq2_oe && card_irq2),
        .fd_select_o, .fd_motor_o, .fd_step_o, .fd_direction_o, .fd_head_o, .fd_rate_o,
        .fd_track0_i, .fd_write_protect_i, .fd_change_i,
        .fd_active_o, .fd_write_o, .fd_format_o, .fd_mfm_o, .fd_index_i, .fd_header_i,
        .fd_c_i, .fd_h_i, .fd_r_i, .fd_n_i, .fd_byte_valid_i, .fd_byte_i, .fd_end_i, .fd_slot_i,
        .fd_sector_begin_o, .fd_sector_end_o, .fd_tx_valid_o, .fd_tx_byte_o, .fd_sector_r_o,
        .hd_present_i, .hd_ro_i,
        .hd0_cyls_i, .hd1_cyls_i, .hd0_heads_i, .hd1_heads_i, .hd0_spt_i, .hd1_spt_i,
        .hd_media_rd_o, .hd_media_wr_o, .hd_media_drive_o,
        .hd_media_lba_o, .hd_media_byte_o, .hd_media_wdata_o,
        .hd_media_rdata_i, .hd_media_err_i
    );
    /* verilator lint_on PINMISSING */

    // Oscillator clock enables on vid_clk_i (25.175 MHz, 28.322 MHz, 14.31818 MHz ISA OSC)
    logic [31:0] acc25, acc28, acc14;
    logic ce25, ce28, ce14;
    always_ff @(posedge vid_clk_i) begin
        if (reset_i) begin
            acc25 <= '0; acc28 <= '0; acc14 <= '0;
            ce25  <= 1'b0; ce28 <= 1'b0; ce14 <= 1'b0;
        end else begin
            if (acc25 + OSC25_HZ >= VID_CLK_HZ) begin
                acc25 <= acc25 + OSC25_HZ - VID_CLK_HZ; ce25 <= 1'b1;
            end else begin
                acc25 <= acc25 + OSC25_HZ; ce25 <= 1'b0;
            end
            if (acc28 + OSC28_HZ >= VID_CLK_HZ) begin
                acc28 <= acc28 + OSC28_HZ - VID_CLK_HZ; ce28 <= 1'b1;
            end else begin
                acc28 <= acc28 + OSC28_HZ; ce28 <= 1'b0;
            end
            if (acc14 + OSC14_HZ >= VID_CLK_HZ) begin
                acc14 <= acc14 + OSC14_HZ - VID_CLK_HZ; ce14 <= 1'b1;
            end else begin
                acc14 <= acc14 + OSC14_HZ; ce14 <= 1'b0;
            end
        end
    end

    /* verilator lint_off PINMISSING */
    ibm_vga #(.ROM_FILE(VGA_ROM_FILE)) vga (
        .clk(vid_clk_i), .rst_n(!reset_i), .reset_drv_i(reset_i),
        .a_i(sa), .d_i(sd_out), .d_o(card_d), .d_oe_o(card_d_oe),
        .ior_n_i(ior_n), .iow_n_i(iow_n), .memr_n_i(smemr_n), .memw_n_i(smemw_n),
        .aen_i(hlda_o), .dack0_n_i(1'b1),
        .irq2_o(card_irq2), .irq2_oe_o(card_irq2_oe),
        .osc25_ce_i(ce25), .osc28_ce_i(ce28), .ext_osc_ce_i(1'b0),
        .load_i(3'b111),
        .pix_en_o, .r_o, .g_o, .b_o, .hsync_o, .vsync_o, .blank_o, .de_o,
        .dbg_reg_addr_i(8'h00), .dbg_plane_i(2'b00), .dbg_mem_addr_i(16'h0000),
        .dbg_dac_i(8'h00)
    );
    /* verilator lint_on PINMISSING */

    sound_blaster #(
        .CARD_MODE(CARD_MODE),
        .BASE_ADDR(10'h220)
    ) u_sound_blaster (
        .clk            (vid_clk_i),
        .rst_n          (!reset_i),
        .reset_drv_i    (reset_i),
        .a_i            (sa),
        .d_i            (sd_out),
        .d_o            (snd_d),
        .d_oe_o         (snd_d_oe),
        .ior_n_i        (ior_n),
        .iow_n_i        (iow_n),
        .aen_i          (hlda_o),
        .osc_ce_i       (ce14),
        .dreq8_o        (snd_dreq8_u),
        .dack8_n_i      (1'b1),
        .dma_wr_i       (1'b0),
        .dreq16_o       (snd_dreq16_u),
        .dack16_n_i     (1'b1),
        .dma_d16_i      (16'd0),
        .irq_o          (snd_irq),
        .sample_l_o     (audio_l_o),
        .sample_r_o     (audio_r_o),
        .sample_valid_o (audio_valid_o)
    );
endmodule
