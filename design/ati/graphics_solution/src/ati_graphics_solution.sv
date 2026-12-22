// ATI Graphics Solution 8-bit ISA display adapter, one model for the three
// chip generations (spec section 1.1):
//   VARIANT 0: Graphics Solution, CW16800-A gate array + MC6845
//   VARIANT 1: Graphics Solution Plus, CW16800-B gate array + MC6845
//   VARIANT 2: Graphics Solution Single Chip (GS-SC), ATI 18700
// Spec: design/ati/graphics_solution/spec/spec.md.
module ati_graphics_solution #(
    parameter FONT_FILE = "",
    parameter VARIANT   = 0
) (
    input  logic        clk,             // selected dot clock (spec 6.1)
    input  logic        rst_n,
    input  logic        sw_mono_default, // DIP SW1 ON
    input  logic        sw_mono_monitor, // DIP SW2/3: TTL monochrome monitor
    // ISA bus, transaction level (spec 3.1)
    input  logic        io_wr,
    input  logic        io_rd,
    input  logic        aen,
    input  logic [9:0]  io_addr,
    input  logic        mem_wr,
    input  logic        mem_rd,
    input  logic [19:0] mem_addr,
    input  logic [7:0]  bus_din,
    output logic [7:0]  bus_dout,
    output logic        bus_dout_en,
    // Monitor connector
    output logic [3:0]  rgbi,            // {I,R,G,B}
    output logic        mono_video,
    output logic        hsync,
    output logic        vsync,
    output logic        display_en,
    output logic [1:0]  clk_sel
);
    `include "ati_gs_defs.svh"
    // ---------------------------------------------------------------------
    // Registers
    // ---------------------------------------------------------------------
    logic [7:0] ctl;         // ATI control (3DFh colour / 3BAh mono write)
    logic [7:0] mono_mode;   // 3B8h
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0] herc_cfg;    // 3BFh (bits 7:2 unused on a Hercules card)
    logic [7:0] color_mode;  // 3D8h
    logic [7:0] color_sel;   // 3D9h
    logic [7:0] ext_mode;    // 3DDh (bits 3:0 unused)
    /* verilator lint_on UNUSEDSIGNAL */

    logic mono_map;
    assign mono_map = ctl[CTL_MONO_MAP];

    // ---------------------------------------------------------------------
    // I/O decode
    // ---------------------------------------------------------------------
    logic [3:0] io_lo;
    logic       io_mono_hit, io_color_hit, io_hit;
    assign io_lo = io_addr[3:0];
    always_comb begin
        io_mono_hit  = mono_map && !aen && (io_addr[9:4] == 6'h3B)
                       && (io_lo <= 4'h8 || io_lo == 4'hA || io_lo == 4'hF);
        io_color_hit = !mono_map && !aen && (io_addr[9:4] == 6'h3D)
                       && (io_lo <= 4'hA || io_lo == 4'hD || io_lo == 4'hF);
        io_hit       = io_mono_hit || io_color_hit;
    end

    logic crtc_sel, crtc_idx_wr, crtc_data_wr;
    assign crtc_sel     = io_hit && !io_lo[3];
    assign crtc_idx_wr  = io_wr && crtc_sel && !io_lo[0];
    assign crtc_data_wr = io_wr && crtc_sel &&  io_lo[0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // ASSUMPTION: reset value from the DIP switches (spec A2).
            ctl        <= sw_mono_default ? 8'h40 : (sw_mono_monitor ? 8'hA0 : 8'h80);
            mono_mode  <= 8'h00;
            herc_cfg   <= 8'h00;
            color_mode <= 8'h00;
            color_sel  <= 8'h00;
            ext_mode   <= 8'h00;
        end else if (io_wr && io_hit) begin
            if (mono_map) begin
                unique case (io_lo)
                    4'h8: mono_mode <= bus_din;
                    4'hA: ctl       <= bus_din;   // ATI control (MS.COM 07A1h)
                    4'hF: herc_cfg  <= bus_din;
                    default: ;
                endcase
            end else begin
                unique case (io_lo)
                    4'h8: color_mode <= bus_din;
                    4'h9: color_sel  <= bus_din;
                    // ASSUMPTION: Plantronics bits 6:4 exist only from the
                    // CW16800-B on (spec A9).
                    4'hD: ext_mode   <= (VARIANT == 0) ? (bus_din & 8'h8F) : bus_din;
                    4'hF: ctl        <= bus_din;  // ATI control (MS.COM 0793h)
                    // ASSUMPTION: 3DAh writes (MS.COM INT 10h hook) ignored (spec A8).
                    default: ;
                endcase
            end
        end
    end

    // ---------------------------------------------------------------------
    // Memory decode (spec 4.1)
    // ---------------------------------------------------------------------
    logic        mem_lo_win, mem_hi_win, mem_hit;
    logic [15:0] vram_cpu_addr;
    logic        pl_gfx;
    assign mem_lo_win = (mem_addr[19:15] == 5'b10110);   // B0000h-B7FFFh
    assign mem_hi_win = (mem_addr[19:15] == 5'b10111);   // B8000h-BFFFFh
    assign pl_gfx     = (ext_mode[5:4] != 2'b00) && color_mode[1];
    always_comb begin
        mem_hit       = 1'b0;
        vram_cpu_addr = {1'b0, mem_addr[14:0]};
        if (!aen) begin
            if (mono_map) begin
                if (mem_lo_win) mem_hit = 1'b1;
                if (mem_hi_win && herc_cfg[1]) begin
                    mem_hit = 1'b1;
                    vram_cpu_addr = {1'b1, mem_addr[14:0]};
                end
            end else begin
                if (mem_lo_win && ext_mode[7]) mem_hit = 1'b1;
                if (mem_hi_win) begin
                    mem_hit = 1'b1;
                    if (ext_mode[7])
                        vram_cpu_addr = {1'b1, mem_addr[14:0]};
                    else if (pl_gfx)
                        vram_cpu_addr = {1'b1, mem_addr[14] ^ ext_mode[6], mem_addr[13:0]};
                    else
                        vram_cpu_addr = {2'b10, mem_addr[13:0]};
                end
            end
        end
    end

    // ---------------------------------------------------------------------
    // Mode decode, character width and dot-clock request
    // ---------------------------------------------------------------------
    logic [3:0] mode;
    logic [3:0] char_last;   // character width minus one
    always_comb begin
        if (mono_map) begin
            mode = (mono_mode[1] && herc_cfg[0]) ? MODE_HGC : MODE_MDA_TEXT;
        end else if (color_mode[1]) begin
            if (ext_mode[7])          mode = MODE_ATI16;
            else if (ext_mode[4])     mode = MODE_PL_320;
            else if (ext_mode[5])     mode = MODE_PL_640;
            else if (color_mode[4])   mode = MODE_CGA_640;
            else                      mode = MODE_CGA_320;
        end else begin
            mode = (color_mode[0] || ctl[CTL_132_COLOR]) ? MODE_CGA_TEXT : MODE_CGA_TEXT40;
        end
        unique case (mode)
            MODE_MDA_TEXT:             char_last = ctl[CTL_132_MONO] ? 4'd7 : 4'd8;
            MODE_CGA_TEXT, MODE_ATI16: char_last = 4'd7;
            default:                   char_last = 4'd15;
        endcase
        // ASSUMPTION: 132-column and emulation clocks (spec A5); ctl[5] and
        // ctl[2] change only the clock and bank selection, no colour-to-shade
        // or mono-to-RGB conversion (spec A7).
        if (mono_map ? ctl[CTL_132_MONO] : ctl[CTL_132_COLOR]) clk_sel = 2'd2;
        else if (mono_map || ctl[CTL_EMULATION])               clk_sel = 2'd1;
        else                                                   clk_sel = 2'd0;
    end

    logic [3:0] dot;
    logic       cclk_en;
    assign cclk_en = (dot >= char_last);
    always_ff @(posedge clk) begin
        if (!rst_n)       dot <= '0;
        else if (cclk_en) dot <= '0;
        else              dot <= dot + 4'd1;
    end

    // ---------------------------------------------------------------------
    // CRTC
    // ---------------------------------------------------------------------
    logic [13:0] ma;
    logic [4:0]  ra, max_scan;
    logic        c_de, c_hs, c_vs, c_cursor, field_start;
    logic [7:0]  crtc_dout;
    ati_gs_crtc u_crtc (
        .clk, .rst_n, .cclk_en,
        .idx_wr(crtc_idx_wr), .data_wr(crtc_data_wr), .din(bus_din), .dout(crtc_dout),
        .ma, .ra, .de(c_de), .hsync(c_hs), .vsync(c_vs), .cursor(c_cursor),
        .field_start, .max_scan
    );

    // Board blink counter, advanced once per field.
    logic [4:0] blink;
    always_ff @(posedge clk) begin
        if (!rst_n)           blink <= '0;
        else if (field_start) blink <= blink + 5'd1;
    end

    // ---------------------------------------------------------------------
    // Display memory and character generator
    // ---------------------------------------------------------------------
    logic [15:0] disp_addr;
    logic [7:0]  disp_q, cpu_q, font_q;
    logic [12:0] font_addr;
    ati_gs_vram u_vram (
        .clk, .cpu_we(mem_wr && mem_hit), .cpu_addr(vram_cpu_addr), .cpu_din(bus_din),
        .cpu_dout(cpu_q), .disp_addr, .disp_dout(disp_q)
    );
    ati_gs_font_rom #(.FONT_FILE(FONT_FILE)) u_font (.clk, .addr(font_addr), .dout(font_q));

    // Fetch addresses for the character the CRTC presents now (spec 4.2).
    logic [15:0] addr_a, addr_b;
    logic [1:0]  ati_bank;
    always_comb begin
        ati_bank = ctl[CTL_EMULATION] ? ra[2:1] : ra[1:0];
        addr_b   = 16'h0000;
        unique case (mode)
            MODE_MDA_TEXT:   addr_a = {1'b0, ma[13:0], 1'b0};
            MODE_HGC:        addr_a = {mono_mode[7] && herc_cfg[1], ra[1:0], ma[11:0], 1'b0};
            MODE_CGA_TEXT, MODE_CGA_TEXT40:
                             addr_a = {2'b10, ma[12:0], 1'b0};
            MODE_ATI16: begin
                addr_a = {1'b0, ati_bank, ma[11:0], 1'b0};
                addr_b = {1'b1, ati_bank, ma[11:0], 1'b0};
            end
            default: begin   // CGA and Plantronics graphics
                addr_a = {2'b10, ra[0], ma[11:0], 1'b0};
                addr_b = {2'b11, ra[0], ma[11:0], 1'b0};
            end
        endcase
        unique case (dot[1:0])
            2'd0: disp_addr = addr_a;
            2'd1: disp_addr = addr_a | 16'd1;
            2'd2: disp_addr = addr_b;
            2'd3: disp_addr = addr_b | 16'd1;
        endcase
    end

    // Fetch stage: bytes arrive one cycle after their address.
    logic [7:0] f_b0, f_b1, f_b2, f_b3, f_font;
    logic       f_font_blank;
    logic       mda_font;
    // ASSUMPTION: font choice from the cell height (spec A1).
    assign mda_font = (mode == MODE_MDA_TEXT) && (max_scan >= 5'd8);
    always_comb begin
        if (mda_font) font_addr = {1'b0, ra[3], f_b0, ra[2:0]};   // 0000h / 0800h
        else          font_addr = {2'b11, f_b0, ra[2:0]};          // 1800h CGA thick
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            f_b0 <= '0; f_b1 <= '0; f_b2 <= '0; f_b3 <= '0; f_font <= '0; f_font_blank <= 1'b0;
        end else begin
            unique case (dot)
                4'd1: f_b0 <= disp_q;
                4'd2: begin
                    f_b1 <= disp_q;
                    f_font_blank <= mda_font && (ra >= 5'd14);
                end
                4'd3: begin f_b2 <= disp_q; f_font <= font_q; end
                4'd4: f_b3 <= disp_q;
                default: ;
            endcase
        end
    end

    // Display stage: loaded at the end of the fetch character.
    logic [7:0] s_b0, s_b1, s_b2, s_b3, s_font;
    logic       s_de, s_hs, s_vs, s_cursor;
    logic [4:0] s_ra;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            s_b0 <= '0; s_b1 <= '0; s_b2 <= '0; s_b3 <= '0; s_font <= '0;
            s_de <= 1'b0; s_hs <= 1'b0; s_vs <= 1'b0; s_cursor <= 1'b0; s_ra <= '0;
        end else if (cclk_en) begin
            s_b0 <= f_b0; s_b1 <= f_b1; s_b2 <= f_b2; s_b3 <= f_b3;
            s_font <= f_font_blank ? 8'h00 : f_font;
            s_de <= c_de; s_hs <= c_hs; s_vs <= c_vs; s_ra <= ra;
            // ASSUMPTION: IBM-style board cursor blink at 1/16 field (spec 4.2).
            s_cursor <= c_cursor && blink[3];
        end
    end

    logic [3:0] pix;
    logic       lit;
    ati_gs_pixel u_pixel (
        .mode, .p(dot), .b0(s_b0), .b1(s_b1), .b2(s_b2), .b3(s_b3), .font(s_font),
        .de(s_de), .cursor(s_cursor), .ra(s_ra), .char_blink(blink[4]),
        .mono_mode, .color_mode, .color_sel, .pix, .lit
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rgbi <= '0; mono_video <= 1'b0; hsync <= 1'b0; vsync <= 1'b0; display_en <= 1'b0;
        end else begin
            rgbi <= pix; mono_video <= lit;
            hsync <= s_hs; vsync <= s_vs; display_en <= s_de;
        end
    end

    // ---------------------------------------------------------------------
    // Bus reads (data valid the cycle after the strobe)
    // ---------------------------------------------------------------------
    logic [7:0] status;
    always_comb begin
        // ASSUMPTION: IBM/Hercules status layouts (spec A4).
        if (mono_map) status = {!vsync, 3'b000, mono_video, 2'b00, hsync};
        else          status = {4'b1111, vsync, 1'b1, 1'b0, !display_en};
    end

    logic       rd_mem, rd_io_en;
    logic [7:0] rd_io_val;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_mem <= 1'b0; rd_io_en <= 1'b0; rd_io_val <= '0;
        end else begin
            rd_mem   <= mem_rd && mem_hit;
            rd_io_en <= 1'b0;
            if (io_rd && io_hit) begin
                if (crtc_sel && io_lo[0]) begin
                    rd_io_en <= 1'b1; rd_io_val <= crtc_dout;
                end else if (io_lo == 4'hA) begin
                    rd_io_en <= 1'b1; rd_io_val <= status;
                end
            end
        end
    end
    assign bus_dout    = rd_mem ? cpu_q : rd_io_val;
    assign bus_dout_en = rd_mem || rd_io_en;

`ifdef FORMAL
    logic f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if (!f_past_valid) assume (!rst_n);
    always_ff @(posedge clk) if (f_past_valid && rst_n) begin
        // Exactly one adapter personality decodes any I/O port.
        assert (!(io_mono_hit && io_color_hit));
        // The dot counter never exceeds the widest (16-dot) character.
        assert (dot <= 4'd15);
        // A colour-mapped card never answers monochrome ports and vice versa.
        if (io_addr[9:4] == 6'h3B) assert (!io_color_hit);
        if (io_addr[9:4] == 6'h3D) assert (!io_mono_hit);
        // Memory outside B0000h-BFFFFh is never decoded.
        if (mem_addr[19:16] != 4'hB) assert (!mem_hit);
        // The CGA window aliases 16 KB unless an extended mode is active.
        if (mem_hit && !mono_map && mem_hi_win && !ext_mode[7] && !pl_gfx)
            assert (vram_cpu_addr[15:14] == 2'b10);
        // The CW16800-A (VARIANT 0) never enters a Plantronics mode.
        if (VARIANT == 0) assert (!pl_gfx && ext_mode[6:4] == 3'b000);
        // Write-only and undecoded registers never drive the data bus.
        if ($past(rst_n) && $past(io_rd) && !$past(io_hit)) assert (!rd_io_en);
        if ($past(rst_n) && $past(io_rd) && $past(io_hit) && $past(io_lo) == 4'h8) assert (!rd_io_en);
        // A memory read drives the bus only when the address decoded.
        if ($past(rst_n) && rd_mem) assert ($past(mem_hit) && $past(mem_rd));
    end
    // Non-vacuity: both personalities, a switch between them, each window.
    always_ff @(posedge clk) if (f_past_valid && rst_n) begin
        cover (io_mono_hit && io_wr && io_lo == 4'hA && bus_din == 8'h80);
        cover (io_color_hit && io_wr && io_lo == 4'hF && bus_din == 8'h40);
        cover (mem_hit && mono_map && mem_hi_win);
        cover (mem_hit && !mono_map && mem_lo_win);
        if (VARIANT != 0) cover (mem_hit && pl_gfx && ext_mode[6]);
        cover (bus_dout_en && rd_mem);
    end
`endif
endmodule
