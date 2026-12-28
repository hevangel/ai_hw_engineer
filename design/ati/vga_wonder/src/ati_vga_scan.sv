// ATI scan unit, shared by the VGA Wonder cards: display address and pixel
// unpacking for the ATI graphics modes and for hardware CGA and Hercules
// graphics. The VGA core still supplies timing, palette, DAC and processor
// access; the card top decodes its registers into the mode inputs.
//
// Formats (18800 spec 5.2, from the Operation Manual App. B):
//   packed8   256 colours, one byte per pixel
//   packed4   two 4-bit pixels per byte
//   four      2 bits per pixel, 16 pixels per address
//   planar16  one bit per map, 8 pixels per address (28800 mode 55h)
//   CGA, Hercules graphics when cga_en / herc_en and the adapter's own
//   graphics bit are set (ASSUMPTION A12)
module ati_vga_scan #(
    parameter int AW = 17
) (
    input  logic        clk,
    input  logic        rst_n,
    // timing from the VGA core
    input  logic        dot_ce,
    input  logic        de,           // display enable of the current dot
    input  logic        vs,
    input  logic        field,        // interlaced: odd field follows
    input  logic        misc_page,    // Misc Output bit 5
    input  logic [31:0] rdata,        // display RAM, one cycle after addr
    // mode, from the card's registers
    input  logic        m_packed8,
    input  logic        m_packed4,
    input  logic        m_four,
    input  logic        m_planar16,
    input  logic        interlace,
    input  logic        cga_en,
    input  logic        herc_en,
    input  logic [AW-1:0] start,      // first display address
    input  logic [AW-1:0] stride,     // addresses per character row
    // snooped VGA CRTC and CGA/Hercules registers
    input  logic [7:0]  crtc09,
    input  logic [7:0]  cga_mode,     // 3D8h
    input  logic [7:0]  cga_color,    // 3D9h
    input  logic [7:0]  herc_mode,    // 3B8h
    input  logic [7:0]  herc_cfg,     // 3BFh
    // to the VGA core
    output logic        take,         // this unit drives the display address
    output logic [AW-1:0] addr,
    output logic [1:0]  sel,          // 0 VGA, 1 4-bit index, 2 byte, 3 colour 0
    output logic [7:0]  pix
);
    logic cga_gfx, herc_gfx;
    assign cga_gfx  = cga_en && cga_mode[1];
    assign herc_gfx = herc_en && herc_mode[1] && herc_cfg[0];
    assign take     = m_packed8 || m_packed4 || m_four || m_planar16 || cga_gfx || herc_gfx;

    // ------------------------------------------------------ line counters
    logic [AW-1:0] line;
    logic [10:0] p, p_next;           // dot within the displayed line
    logic [9:0]  y;                   // displayed scan line
    logic [5:0]  rep, rep_max;
    logic        de_q, fresh;

    assign rep_max = crtc09[7] ? {crtc09[4:0], 1'b1} : {1'b0, crtc09[4:0]};
    assign p_next  = !dot_ce ? p : de ? p + 11'd1 : 11'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            line <= '0; p <= '0; y <= '0; rep <= '0; de_q <= 1'b0; fresh <= 1'b1;
        end else begin
            p <= p_next;
            if (vs) fresh <= 1'b1;
            if (fresh && !de) begin
                line <= start + (interlace && field ? stride : AW'(0));
                y    <= {9'd0, interlace && field};
                rep  <= '0;
            end
            if (dot_ce) begin
                de_q <= de;
                if (de) fresh <= 1'b0;
                if (de_q && !de) begin                       // end of a line
                    y <= y + (interlace ? 10'd2 : 10'd1);
                    if (rep >= rep_max) begin
                        rep  <= '0;
                        line <= line + (interlace ? stride << 1 : stride);
                    end else rep <= rep + 6'd1;
                end
            end
        end
    end

    // ------------------------------------------------------- address
    // CGA: 200 lines doubled, two 8 KB banks, 80 bytes. Hercules: 348 lines,
    // four 8 KB banks, 90 bytes. Bytes sit in maps 0/1 as the processor's
    // odd/even writes leave them.
    logic [15:0] cga_off, herc_off, emu_off;
    assign cga_off  = {2'b00, y[1], 13'd0} + {8'd0, y[9:2]} * 16'd80 + {8'd0, p[10:3]};
    assign herc_off = {herc_mode[7] && herc_cfg[1], y[1:0], 13'd0}
                      + {8'd0, y[9:2]} * 16'd90 + {8'd0, p[10:3]};
    assign emu_off  = herc_gfx ? herc_off : cga_off;

    logic [15:0] cga_next, herc_next, emu_next;
    assign cga_next  = {2'b00, y[1], 13'd0} + {8'd0, y[9:2]} * 16'd80 + {8'd0, p_next[10:3]};
    assign herc_next = {herc_mode[7] && herc_cfg[1], y[1:0], 13'd0}
                       + {8'd0, y[9:2]} * 16'd90 + {8'd0, p_next[10:3]};
    assign emu_next  = herc_gfx ? herc_next : cga_next;

    always_comb begin
        if (herc_gfx || cga_gfx)     addr = AW'({emu_next[15:1], !misc_page});
        else if (m_packed4 || m_planar16) addr = line + AW'(p_next[10:3]);
        else if (m_packed8)          addr = line + AW'(p_next[10:2]);
        else                         addr = line + AW'(p_next[10:4]);
    end

    // ------------------------------------------------------- pixels
    logic [7:0] pbyte, ebyte;
    logic [1:0] plane;
    assign plane = m_packed4 ? p[2:1] : p[1:0];
    assign pbyte = rdata[8*plane +: 8];
    assign ebyte = rdata[8*emu_off[0] +: 8];

    logic       bit1;
    logic [1:0] two;
    logic [1:0] quad;
    assign bit1 = ebyte[3'd7 - p[2:0]];
    assign two  = ebyte[{2'd3 - p[2:1], 1'b0} +: 2];
    // mode 67h: eight byte positions, two pixels each, maps 2/3 first
    assign quad = p[0] ? {rdata[5'd8  + {2'b00, 3'd7 - p[3:1]}], rdata[5'd0  + {2'b00, 3'd7 - p[3:1]}]}
                       : {rdata[5'd24 + {2'b00, 3'd7 - p[3:1]}], rdata[5'd16 + {2'b00, 3'd7 - p[3:1]}]};

    // CGA 320x200 palette: 3D9h bit 5 cyan set, bit 4 intensity; 3D8h bit 2
    // (colour burst off) gives cyan/red/white
    logic [3:0] cga4;
    always_comb begin
        if (two == 2'd0)     cga4 = cga_color[3:0];
        else if (cga_mode[2]) cga4 = {cga_color[4], two == 2'd1 ? 3'd3 : two == 2'd2 ? 3'd4 : 3'd7};
        else                 cga4 = {cga_color[4], two, cga_color[5]};
    end

    always_comb begin
        sel = 2'd0;
        pix = 8'h00;
        if (herc_gfx) begin
            sel = (!herc_mode[3] || y >= 10'd348) ? 2'd3 : 2'd1;
            pix = {4'd0, bit1 ? 4'h7 : 4'h0};
        end else if (cga_gfx) begin
            sel = !cga_mode[3] ? 2'd3 : 2'd1;
            pix = {4'd0, cga_mode[4] ? (bit1 ? cga_color[3:0] : 4'h0) : cga4};
        end else if (m_planar16) begin
            sel = 2'd1;
            pix = {4'd0, rdata[5'd24 + {2'b00, 3'd7 - p[2:0]}], rdata[5'd16 + {2'b00, 3'd7 - p[2:0]}],
                   rdata[5'd8 + {2'b00, 3'd7 - p[2:0]}], rdata[{2'b00, 3'd7 - p[2:0]}]};
        end else if (m_packed4) begin
            sel = 2'd1;                              // ASSUMPTION A11: high nibble first
            pix = {4'd0, p[0] ? pbyte[3:0] : pbyte[7:4]};
        end else if (m_packed8) begin
            sel = 2'd2;
            pix = pbyte;
        end else if (m_four) begin
            sel = 2'd1;
            pix = {6'd0, quad};
        end
    end
endmodule
