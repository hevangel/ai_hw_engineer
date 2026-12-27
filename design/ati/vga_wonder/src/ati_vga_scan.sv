// VGA Wonder scan unit: display address and pixel unpacking for the ATI
// graphics modes and for hardware CGA and Hercules graphics. The VGA core
// still supplies timing, palette, DAC and processor access.
//
// Modes (spec 5.2; formats from the Operation Manual App. B):
//   packed 8 bpp  B0h 256-colour bit, B6h bit 4 = 0   modes 61h-63h
//   packed 4 bpp  same with B6h bit 4 = 1             mode 65h
//   planar 2 bpp  B6h bit 3                           mode 67h
//   CGA           B4h bit 0 and 3D8h bit 1            (ASSUMPTION A12)
//   Hercules      B4h bit 1 and 3B8h bit 1            (ASSUMPTION A12)
module ati_vga_scan (
    input  logic        clk,
    input  logic        rst_n,
    // timing from the VGA core
    input  logic        dot_ce,
    input  logic        de,           // display enable of the current dot
    input  logic        vs,
    input  logic        field,        // interlaced: odd field follows
    input  logic        misc_page,    // Misc Output bit 5
    input  logic [31:0] rdata,        // display RAM, one cycle after addr
    // ATI registers
    input  logic [7:0]  r_b0,
    input  logic [7:0]  r_b2,
    input  logic [7:0]  r_b4,
    input  logic [7:0]  r_b6,
    // snooped VGA CRTC and CGA/Hercules registers
    input  logic [7:0]  crtc09,
    input  logic [15:0] crtc_start,
    input  logic [7:0]  crtc_offset,
    input  logic [7:0]  cga_mode,     // 3D8h
    input  logic [7:0]  cga_color,    // 3D9h
    input  logic [7:0]  herc_mode,    // 3B8h
    input  logic [7:0]  herc_cfg,     // 3BFh
    // to the VGA core
    output logic        take,         // this unit drives the display address
    output logic [16:0] addr,
    output logic [1:0]  sel,          // 0 VGA, 1 4-bit index, 2 byte, 3 colour 0
    output logic [7:0]  pix,
    output logic        planar_hi     // planar display address bit 16 (B0h bit 6)
);
    logic packed_md, packed4, four, cga_gfx, herc_gfx, interlace;
    assign packed_md = |(r_b0 & 8'h26);
    assign packed4   = packed_md && r_b6[4];
    assign four      = !packed_md && r_b6[3] && !r_b6[4];
    assign cga_gfx   = r_b4[0] && cga_mode[1];
    assign herc_gfx  = r_b4[1] && herc_mode[1] && herc_cfg[0];
    assign interlace = r_b2[0];
    assign take      = packed_md || four || cga_gfx || herc_gfx;
    assign planar_hi = r_b0[6] && !packed_md;

    // ------------------------------------------------------ line counters
    logic [16:0] line, start, stride;
    logic [10:0] p, p_next;           // dot within the displayed line
    logic [9:0]  y;                   // displayed scan line
    logic [5:0]  rep, rep_max;
    logic        de_q, fresh;

    // ASSUMPTION A7: B0h bit 4 doubles start and offset (512 KB layout)
    assign start   = r_b0[4] ? {r_b0[6], crtc_start} << 1 : {r_b0[7], r_b0[6], crtc_start[14:0]};
    assign stride  = r_b0[4] ? {7'd0, crtc_offset, 2'b00} : {8'd0, crtc_offset, 1'b0};
    assign rep_max = crtc09[7] ? {crtc09[4:0], 1'b1} : {1'b0, crtc09[4:0]};
    assign p_next  = !dot_ce ? p : de ? p + 11'd1 : 11'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            line <= '0; p <= '0; y <= '0; rep <= '0; de_q <= 1'b0; fresh <= 1'b1;
        end else begin
            p <= p_next;
            if (vs) fresh <= 1'b1;
            if (fresh && !de) begin
                line <= start + (interlace && field ? stride : 17'd0);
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
        if (herc_gfx || cga_gfx) addr = {1'b0, emu_next[15:1], !misc_page};
        else if (packed4)        addr = line + {9'd0, p_next[10:3]};
        else if (packed_md)      addr = line + {8'd0, p_next[10:2]};
        else                     addr = line + {10'd0, p_next[10:4]};
    end

    // ------------------------------------------------------- pixels
    logic [7:0] pbyte, ebyte;
    logic [1:0] plane;
    assign plane = packed4 ? p[2:1] : p[1:0];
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
        end else if (packed4) begin
            sel = 2'd1;                              // ASSUMPTION A11: high nibble first
            pix = {4'd0, p[0] ? pbyte[3:0] : pbyte[7:4]};
        end else if (packed_md) begin
            sel = 2'd2;
            pix = pbyte;
        end else if (four) begin
            sel = 2'd1;
            pix = {6'd0, quad};
        end
    end
endmodule
