// ATI EGA Wonder (1987, P/N 16892 rev 1), card top.
//
// The board's EGA is a Chips & Technologies 82C431-434 set. No C&T
// datasheet has been found, so the EGA function is the IBM EGA model in
// design/ibm_ega (reused, unmodified), on the assumption that the C&T set is
// register-compatible with it (ASSUMPTION A14). Around it:
//   * ati_egaw_gate: ATI registers at 2C8h/2C9h, SoftSense trap FIFO and NMI;
//   * ati_egaw_rom: the 32 KB ATI BIOS at C0000h-C7FFFh, which replaces the
//     IBM ROM (ibm_ega is built without ROM_FILE and its ROM data is never
//     selected);
//   * switches 5-8 on Input Status 0 bits 0-3 (ASSUMPTION A10: 5-7 monitor
//     type; A15: SW8 = ATI enhanced features, bit 3 = 1 = OFF);
//   * write blocking: a trapped write never reaches the EGA.
//
// Not modelled: the 48.771/54.000 MHz clock generator and the sequencer
// divide select (A11), so the card runs the IBM EGA clock inputs; the
// monitor conversions (double scan, RGB interlace, TTL shades, composite);
// the 800+ registers. Spec: design/ati/ega_wonder/spec/spec.md 5.13.
module ati_ega_wonder #(
    parameter ROM_FILE = ""
) (
    input  logic        clk,
    input  logic        rst_n,
    // ISA slot
    input  logic        reset_drv_i,
    input  logic [19:0] a_i,
    input  logic [7:0]  d_i,
    output logic [7:0]  d_o,
    output logic        d_oe_o,
    input  logic        ior_n_i,
    input  logic        iow_n_i,
    input  logic        memr_n_i,
    input  logic        memw_n_i,
    input  logic        aen_i,
    output logic        nmi_o,          // I/O channel check, high = NMI requested
    output logic        irq2_o,
    output logic        irq2_oe_o,
    // dot clock enables (IBM EGA inputs; see header)
    input  logic        osc14_ce_i,
    input  logic        osc16_ce_i,
    input  logic        ext_osc_ce_i,
    // board configuration
    input  logic [3:0]  sw_i,           // SW1-SW4 as ibm_ega sw_i (1 = OFF)
    input  logic [3:0]  sw58_i,         // SW5-SW8, bit 0 = SW5, 1 = OFF (A10, A15)
    input  logic        base_3xx_i,     // jumper P6 for the ATI ports
    // monitor
    output logic        pix_en_o,
    output logic [5:0]  video_o,
    output logic        hsync_o,
    output logic        vsync_o,
    output logic        blank_o,
    output logic        de_o,
    output logic        clk_sel2_o,     // ATI 01h bit 6 (A11), for a clock generator
    output logic        trap_o          // this write strobe is trapped (bench visibility)
);
    // ------------------------------------------------------ ATI gate array
    logic iow_q;
    always_ff @(posedge clk) iow_q <= rst_n ? iow_n_i : 1'b1;
    logic io_wr_pulse;                  // first clock of an I/O write strobe
    assign io_wr_pulse = !iow_n_i && iow_q;

    logic [7:0] g_dout;
    logic       g_dout_en, g_block;
    ati_egaw_gate u_gate (
        .clk, .rst_n, .base_3xx(base_3xx_i),
        .io_wr(io_wr_pulse), .io_rd(!ior_n_i), .aen(aen_i), .io_addr(a_i[9:0]),
        .bus_din(d_i), .bus_dout(g_dout), .bus_dout_en(g_dout_en),
        .ega_wr_block(g_block), .nmi(nmi_o), .clk_sel2(clk_sel2_o));

    // hold the block for the rest of the strobe
    logic blk_q;
    always_ff @(posedge clk) begin
        if (!rst_n || iow_n_i) blk_q <= 1'b0;
        else if (g_block)      blk_q <= 1'b1;
    end
    assign trap_o = g_block || blk_q;

    // ------------------------------------------------------ EGA
    logic [7:0] e_dout;
    logic       e_dout_en;
    /* verilator lint_off PINCONNECTEMPTY */
    ibm_ega #(.ROM_FILE("")) u_ega (
        .clk, .rst_n,
        .reset_drv_i, .a_i, .d_i, .d_o(e_dout), .d_oe_o(e_dout_en),
        .ior_n_i, .iow_n_i(iow_n_i || trap_o), .memr_n_i, .memw_n_i, .aen_i,
        .dack0_n_i(1'b1), .irq2_o, .irq2_oe_o, .iochrdy_o(), .iochrdy_oe_o(),
        .osc14_ce_i, .osc16_ce_i, .ext_osc_ce_i,
        .sw_i, .p1_i(1'b1), .p3_i(1'b1),
        .feat_i(2'b11),                 // empty feature connector (E25)
        .fc_o(), .lpen_n_i(1'b1), .lpen_sw_n_i(1'b1),
        .pix_en_o, .video_o, .hsync_o, .vsync_o, .video_oe_o(), .blank_o, .de_o,
        .dbg_reg_addr_i(8'h00), .dbg_reg_data_o(), .dbg_plane_i(2'd0),
        .dbg_mem_addr_i(16'h0000), .dbg_mem_data_o());
    /* verilator lint_on PINCONNECTEMPTY */

    // ------------------------------------------------------ ATI BIOS ROM
    logic [7:0] rom_d;
    ati_egaw_rom #(.ROM_FILE(ROM_FILE)) u_rom (.clk, .addr(a_i[14:0]), .rdata(rom_d));

    // ------------------------------------------------------ data bus
    logic rom_sel, isr0_rd;
    assign rom_sel = !memr_n_i && a_i[19:15] == 5'b11000;          // C0000h-C7FFFh
    assign isr0_rd = !ior_n_i && !aen_i && a_i[9:0] == 10'h3C2;
    always_comb begin
        d_oe_o = g_dout_en || rom_sel || e_dout_en;
        if (g_dout_en)                 d_o = g_dout;
        else if (rom_sel)              d_o = rom_d;
        else if (isr0_rd && e_dout_en) d_o = {e_dout[7:4], sw58_i};      // A10, A15
        else                           d_o = e_dout;
    end
endmodule
