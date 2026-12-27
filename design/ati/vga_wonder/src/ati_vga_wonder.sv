// ATI VGA Wonder (18800) card top, first stage.
//
// The VGA function is design/ibm_vga, reused unmodified, on the manual's
// claim of register compatibility (ASSUMPTION A4). Around it: the ATI
// registers (ati18800_regs), the ATI BIOS ROM in place of IBM's, and the
// pins of the external 93C46.
//
// Not modelled in this stage (spec section 6): the 512 KB memory and page
// register, packed 256-colour and 1024x768 scan-out, ATI clock selection
// (the oscillator enables are inputs), B4h CRTC write protection, CGA and
// Hercules emulation, the bus mouse and the 16-bit data path.
module ati_vga_wonder #(
    parameter ROM_FILE = ""
) (
    input  logic        clk,
    input  logic        rst_n,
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
    output logic        irq2_o,
    output logic        irq2_oe_o,
    input  logic        osc25_ce_i,
    input  logic        osc28_ce_i,
    input  logic        ext_osc_ce_i,
    input  logic [2:0]  load_i,          // analog monitor load
    input  logic        mem_512k_i,
    output logic        ee_cs_o,
    output logic        ee_sk_o,
    output logic        ee_di_o,
    input  logic        ee_do_i,
    output logic [3:0]  page_o,          // ATI page, not yet wired to memory
    output logic        pix_en_o,
    output logic [5:0]  r_o,
    output logic [5:0]  g_o,
    output logic [5:0]  b_o,
    output logic        hsync_o,
    output logic        vsync_o,
    output logic        blank_o,
    output logic        de_o
);
    logic iow_q;
    always_ff @(posedge clk) iow_q <= rst_n ? iow_n_i : 1'b1;

    logic [7:0] ati_d, vga_d, rom_d;
    logic       ati_oe, vga_oe;
    ati18800_regs u_ati (
        .clk, .rst_n, .io_wr(!iow_n_i && iow_q), .io_rd(!ior_n_i), .aen(aen_i),
        .io_addr(a_i[15:0]), .bus_din(d_i), .bus_dout(ati_d), .bus_dout_en(ati_oe),
        .mem_512k(mem_512k_i), .ee_cs(ee_cs_o), .ee_sk(ee_sk_o), .ee_di(ee_di_o),
        .ee_do(ee_do_i), .page(page_o));

    /* verilator lint_off PINCONNECTEMPTY */
    ibm_vga #(.ROM_FILE("")) u_vga (
        .clk, .rst_n, .reset_drv_i, .a_i, .d_i, .d_o(vga_d), .d_oe_o(vga_oe),
        .ior_n_i, .iow_n_i, .memr_n_i, .memw_n_i, .aen_i, .dack0_n_i(1'b1),
        .irq2_o, .irq2_oe_o, .iochrdy_o(), .iochrdy_oe_o(),
        .osc25_ce_i, .osc28_ce_i, .ext_osc_ce_i, .load_i,
        .pix_en_o, .r_o, .g_o, .b_o, .hsync_o, .vsync_o, .blank_o, .de_o,
        .dbg_reg_addr_i(8'h00), .dbg_reg_data_o(), .dbg_plane_i(2'd0),
        .dbg_mem_addr_i(16'h0000), .dbg_mem_data_o(), .dbg_dac_i(8'h00), .dbg_dac_o());
    /* verilator lint_on PINCONNECTEMPTY */

    ati_vga_rom #(.ROM_FILE(ROM_FILE)) u_rom (.clk, .addr(a_i[14:0]), .rdata(rom_d));

    logic rom_sel;
    assign rom_sel = !memr_n_i && a_i[19:15] == 5'b11000;
    always_comb begin
        d_oe_o = ati_oe || rom_sel || vga_oe;
        if (ati_oe)       d_o = ati_d;
        else if (rom_sel) d_o = rom_d;
        else              d_o = vga_d;
    end
endmodule
