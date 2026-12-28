// ATI VGA Wonder+ class card (28800-5) top.
//
// The VGA function is design/ibm_vga built with ATI_VGA_EXT and 18 map address
// bits (1 MB). Around it: the 28800 registers, the ATI scan unit shared with
// design/ati/vga_wonder, an InPort mouse, the ATI BIOS ROM and the 93C46 pins.
//
// Clock generation is outside: clk_sel_o and clk_div_o name the crystal and
// divider the registers select (spec 4.3); the generator returns dot_ce_i. The 16-bit bus path is not modelled (8-bit slot).
module ati_vga_wonder_plus #(
    parameter ROM_FILE = "",
    parameter int MOUSE_TICK_CLKS = 838_000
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
    input  logic        dot_ce_i,        // from the clock generator
    output logic [3:0]  clk_sel_o,       // {B9h bit 1, BEh bit 4, Misc 3-2}
    output logic [1:0]  clk_div_o,       // B8h bits 7-6: divide by 1, 2, 3, 4
    input  logic [2:0]  load_i,          // analog monitor load
    input  logic [1:0]  mem_size_i,      // 0: 256 KB, 1: 512 KB, 2: 1 MB
    output logic        ee_cs_o,
    output logic        ee_sk_o,
    output logic        ee_di_o,
    input  logic        ee_do_i,
    // bus mouse
    input  logic        mouse_en_i,
    input  logic        mouse_sec_i,
    input  logic [1:0]  mouse_xq_i,
    input  logic [1:0]  mouse_yq_i,
    input  logic [2:0]  mouse_button_n_i,
    output logic        mouse_irq_o,
    // video
    output logic        pix_en_o,
    output logic [5:0]  r_o,
    output logic [5:0]  g_o,
    output logic [5:0]  b_o,
    output logic        hsync_o,
    output logic        vsync_o,
    output logic        blank_o,
    output logic        de_o,
    output logic        field_o          // interlaced modes: 1 in the odd field (no
                                         // half-line sync offset is generated)
);
    // ------------------------------------------------------ bus events
    logic iow_q;
    always_ff @(posedge clk) iow_q <= rst_n ? iow_n_i : 1'b1;
    logic io_wr_pulse;
    assign io_wr_pulse = !iow_n_i && iow_q;

    // ------------------------------------------------------ ATI registers
    logic [7:0] ati_d, r_a3, r_b0, r_b2, r_b3, r_b4, r_b5, r_b6, r_b8, r_b9, r_be;
    logic       ati_oe;
    ati28800_regs u_ati (
        .clk, .rst_n, .io_wr(io_wr_pulse), .io_rd(!ior_n_i), .aen(aen_i),
        .io_addr(a_i[15:0]), .bus_din(d_i), .bus_dout(ati_d), .bus_dout_en(ati_oe),
        .mem_size(mem_size_i), .ee_cs(ee_cs_o), .ee_sk(ee_sk_o), .ee_di(ee_di_o),
        .ee_do(ee_do_i), .r_a3, .r_b0, .r_b2, .r_b3, .r_b4, .r_b5, .r_b6, .r_b8, .r_b9, .r_be);

    // ------------------------------------------------------ snooped registers
    // the CRTC fields the scan unit needs, and the CGA/Hercules ports the
    // VGA core does not decode
    logic       io_w, emu;
    logic [4:0] crtc_idx;
    logic [7:0] crtc09, crtc0c, crtc0d, crtc13, cga_mode, cga_color, herc_mode, herc_cfg, misc_q;
    assign io_w = io_wr_pulse && !aen_i && a_i[15:10] == 6'd0;
    assign emu  = r_b4[0] || r_b4[1];
    logic crtc_port;
    assign crtc_port = io_w && a_i[9:4] == (misc_q[0] ? 6'h3D : 6'h3B) && a_i[3:1] == 3'b010;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            crtc_idx <= '0; crtc09 <= '0; crtc0c <= '0; crtc0d <= '0; crtc13 <= '0;
            cga_mode <= '0; cga_color <= '0; herc_mode <= '0; herc_cfg <= '0; misc_q <= '0;
        end else begin
            if (io_w && a_i[9:0] == 10'h3C2) misc_q <= d_i;
            if (crtc_port && !a_i[0]) crtc_idx <= d_i[4:0];
            if (crtc_port && a_i[0]) begin
                if (crtc_idx == 5'h09 && !r_b4[2]) crtc09 <= d_i;
                if (crtc_idx == 5'h0C) crtc0c <= d_i;
                if (crtc_idx == 5'h0D) crtc0d <= d_i;
                if (crtc_idx == 5'h13) crtc13 <= d_i;
            end
            if (io_w && a_i[9:0] == 10'h3D8) cga_mode <= d_i;
            if (io_w && a_i[9:0] == 10'h3D9) cga_color <= d_i;
            if (io_w && a_i[9:0] == 10'h3B8) herc_mode <= d_i;
            if (io_w && a_i[9:0] == 10'h3BF) herc_cfg <= d_i;
        end
    end

    // ------------------------------------------------------ scan unit
    logic        take, x_dot_ce, x_de, x_vs, x_text, x_field, x_misc_page;
    logic [17:0] scan_addr, start, stride, crtc_start;
    logic [1:0]  scan_sel;
    logic [7:0]  scan_pix;
    logic [31:0] x_rdata;
    logic        packed_md, m_packed8, m_packed4, m_four, m_planar16, interlace;
    assign packed_md  = r_b0[5];
    assign m_packed8  = packed_md && !r_b6[4];
    assign m_packed4  = packed_md && r_b6[4];
    assign m_planar16 = !packed_md && r_b3[6];
    assign m_four     = !packed_md && !r_b3[6] && r_b6[4:3] == 2'b01;
    assign interlace  = r_be[1];
    // ASSUMPTION P3: 256-colour start addresses count in pairs of words and
    // offsets in 8 bytes per map; 55h offsets likewise (vgadoc B3h bit 6)
    assign crtc_start = {r_a3[4], r_b0[6], crtc0c, crtc0d};
    assign start  = m_packed8 ? crtc_start << 1 : crtc_start;
    assign stride = (packed_md || m_planar16) ? {8'd0, crtc13, 2'b00} : {9'd0, crtc13, 1'b0};

    ati_vga_scan #(.AW(18)) u_scan (
        .clk, .rst_n, .dot_ce(x_dot_ce), .de(x_de), .vs(x_vs), .field(x_field),
        .misc_page(x_misc_page), .rdata(x_rdata), .m_packed8, .m_packed4, .m_four,
        .m_planar16, .interlace, .cga_en(r_b4[0]), .herc_en(r_b4[1]),
        .start, .stride, .crtc09, .cga_mode, .cga_color, .herc_mode, .herc_cfg,
        .take, .addr(scan_addr), .sel(scan_sel), .pix(scan_pix));

    // ------------------------------------------------------ VGA core
    // 64 KB banks in B2h: one for both directions, or with BEh bit 3 separate
    // read (bits 0, 7-5) and write (bits 4-1) banks
    logic [3:0]  bank_wr, bank_rd;
    logic [1:0]  mem_hi;
    assign bank_wr = r_b2[4:1];
    assign bank_rd = r_be[3] ? {r_b2[0], r_b2[7:5]} : r_b2[4:1];
    assign mem_hi  = mem_size_i == 2'd2 ? 2'b11 : mem_size_i == 2'd1 ? 2'b01 : 2'b00;

    logic [7:0] protect;
    // ASSUMPTION A13: with CGA or Hercules emulation on, software written for
    // those cards must not reprogram the VGA timing registers
    assign protect = r_b4 | (emu ? 8'h4C : 8'h00);

    logic [7:0] vga_d, rom_d;
    logic       vga_oe;
    /* verilator lint_off PINCONNECTEMPTY */
    ibm_vga #(.ROM_FILE(""), .X_AW(18)) u_vga (
        .clk, .rst_n, .reset_drv_i, .a_i, .d_i, .d_o(vga_d), .d_oe_o(vga_oe),
        .ior_n_i, .iow_n_i, .memr_n_i, .memw_n_i, .aen_i, .dack0_n_i(1'b1),
        .irq2_o, .irq2_oe_o, .iochrdy_o(), .iochrdy_oe_o(),
        .osc25_ce_i(1'b0), .osc28_ce_i(1'b0), .ext_osc_ce_i(1'b0), .load_i, .x_ce(dot_ce_i),
        .x_ext_clk(1'b1),
        .pix_en_o, .r_o, .g_o, .b_o, .hsync_o, .vsync_o, .blank_o, .de_o,
        .dbg_reg_addr_i(8'h00), .dbg_reg_data_o(), .dbg_plane_i(2'd0),
        .dbg_mem_addr_i(16'h0000), .dbg_mem_data_o(), .dbg_dac_i(8'h00), .dbg_dac_o(),
        // ASSUMPTION P7: the BIOS sets B5h bits 1-0 for monitor sensing with
        // the screen off; the comparator then sees palette entry 0
        .x_dac0(&r_b5[1:0]), .x_mem_hi(mem_hi), .x_packed(packed_md), .x_wide16(|r_b6[4:3]),
        .x_interlace(interlace), .x_page_rd(bank_rd), .x_page_wr(bank_wr),
        .x_planar_bank(1'b1), .x_start_hi({r_a3[4], r_b0[6]}),
        .x_protect(protect), .x_win64(r_b4[1] && herc_cfg[1]), .x_take(take),
        .x_addr(scan_addr), .x_sel(scan_sel), .x_pix(scan_pix),
        .x_dot_ce, .x_de, .x_vs, .x_text, .x_field, .x_rdata, .x_misc_page);
    /* verilator lint_on PINCONNECTEMPTY */

    // ------------------------------------------------------ mouse, ROM
    logic [7:0] ms_d;
    logic       ms_oe;
    ati_inport_mouse #(.TICK_CLKS(MOUSE_TICK_CLKS)) u_mouse (
        .clk, .rst_n, .enable(mouse_en_i), .secondary(mouse_sec_i),
        .io_wr(io_wr_pulse && a_i[15:10] == 6'd0), .io_rd(!ior_n_i && a_i[15:10] == 6'd0),
        .aen(aen_i), .io_addr(a_i[9:0]), .bus_din(d_i), .bus_dout(ms_d), .bus_dout_en(ms_oe),
        .xq(mouse_xq_i), .yq(mouse_yq_i), .button_n(mouse_button_n_i), .irq(mouse_irq_o));

    ati_vga_rom #(.ROM_FILE(ROM_FILE)) u_rom (.clk, .addr(a_i[14:0]), .rdata(rom_d));

    // the CRTC flips its field bit at the frame restart, before display
    always_ff @(posedge clk) begin
        if (!rst_n)    field_o <= 1'b0;
        else if (x_de) field_o <= interlace && x_field;
    end

    assign clk_sel_o = {r_b9[1], r_be[4], misc_q[3:2]};
    assign clk_div_o = r_b8[7:6];

    logic rom_sel, herc_status;
    assign rom_sel = !memr_n_i && a_i[19:15] == 5'b11000;
    // Hercules software reads vertical sync in 3BAh bit 7 (0 = retrace)
    assign herc_status = r_b4[1] && !ior_n_i && !aen_i && a_i[9:0] == 10'h3BA;
    always_comb begin
        d_oe_o = ati_oe || ms_oe || rom_sel || vga_oe;
        if (ati_oe)           d_o = ati_d;
        else if (ms_oe)       d_o = ms_d;
        else if (rom_sel)     d_o = rom_d;
        else if (herc_status) d_o = {!x_vs, vga_d[6:0]};
        else                  d_o = vga_d;
    end

    logic unused;
    assign unused = ^{x_text, r_b5, r_a3, r_b3, r_b8, r_b9, misc_q};
endmodule
