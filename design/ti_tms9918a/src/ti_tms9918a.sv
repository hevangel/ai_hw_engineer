// TI TMS9918A Video Display Processor (functional, pixel-timed).
//
// One clock is the 10.738635 MHz crystal; two clocks make one pixel; a line
// is 342 pixels and an NTSC frame 262 lines. Each pixel has two VRAM slots:
// the display engine uses the first and the CPU port the second, so CPU
// accesses never wait. VRAM is an external synchronous RAM (read data one
// clock after the address).
//
// Modes: Graphics I, Graphics II, Multicolor and Text. Sprites: 32 entries,
// four per line, 8x8/16x16, magnify, early clock, fifth-sprite and
// coincidence status. See spec/spec.md for the assumption ledger.
module ti_tms9918a (
    input  logic        clk,
    input  logic        rst_n,

    // CPU port: one-clock strobes, mode_i = MODE pin (0 data, 1 control).
    input  logic        cpu_rd_i,
    input  logic        cpu_wr_i,
    input  logic        mode_i,
    input  logic [7:0]  cpu_wdata_i,
    output logic [7:0]  cpu_rdata_o,
    output logic        int_n_o,

    // VRAM
    output logic [13:0] vram_addr_o,
    output logic        vram_we_o,
    output logic [7:0]  vram_wdata_o,
    input  logic [7:0]  vram_rdata_i,

    // Video: color_o is the TMS palette index of pixel (hpos_o, vpos_o),
    // valid while pix_valid_o (one clock per pixel).
    output logic        pix_valid_o,
    output logic [8:0]  hpos_o,
    output logic [8:0]  vpos_o,
    output logic        active_o,
    output logic [3:0]  color_o,
    output logic        frame_o      // one clock at the end of line 191
);
  localparam logic [8:0] H_LAST = 9'd341;
  localparam logic [8:0] V_LAST = 9'd261;

  logic       phase;
  logic [8:0] hc, vc;

  logic [7:0] regs [8];
  wire mode_text  = regs[1][4];
  wire mode_multi = regs[1][3];
  wire mode_g2    = regs[0][1];
  wire display_on = regs[1][6];

  // ------------------------------------------------------------- CPU port
  logic        second;       // control port expects its second byte
  logic [7:0]  latch;
  logic [13:0] addr;
  logic [7:0]  readbuf;
  logic        pend, pend_we, pend_load;
  logic [13:0] pend_addr;
  logic [7:0]  pend_data;

  logic        f_int, f_5s, f_coll;
  logic [4:0]  f_num;

  assign cpu_rdata_o = mode_i ? {f_int, f_5s, f_coll, f_num} : readbuf;
  assign int_n_o     = !(f_int && regs[1][5]);

  // ------------------------------------------------------- display engine
  wire [8:0] next_line = (vc == V_LAST) ? 9'd0 : vc + 9'd1;

  // Background fetch position. Graphics modes fetch tile g+1 while tile g
  // is shown, and tile 0 of the next line at the end of the line. Text mode
  // has 40 six-pixel cells from x = 6 (the manual's text-mode left border is six
  // pixels wider than the graphics one).
  logic       bg_fetch;
  logic [2:0] bg_step;       // position inside the fetch group
  logic       bg_last;       // last pixel of the group: load the shifter
  logic [5:0] bg_col;
  logic [7:0] bg_line;
  logic [2:0] text_step;     // hc mod 6
  logic [5:0] text_col;      // hc / 6

  always_comb begin
    bg_fetch = 1'b0;
    bg_step  = hc[2:0];
    bg_last  = 1'b0;
    bg_col   = 6'd0;
    bg_line  = vc[7:0];
    if (mode_text) begin
      bg_step  = text_step;
      bg_col   = text_col;
      bg_fetch = (vc < 9'd192) && (hc < 9'd240);
      bg_last  = bg_fetch && (text_step == 3'd5);
    end else if (hc < 9'd248) begin
      bg_col   = {1'b0, hc[7:3]} + 6'd1;
      bg_fetch = (vc < 9'd192);
      bg_last  = bg_fetch && (hc[2:0] == 3'd7);
    end else if (hc >= 9'd334) begin
      // The window ends on the last pixel of the line, so the shifter is
      // loaded exactly when x = 0 comes next (342 is not a multiple of 8).
      bg_step  = hc[2:0] - 3'd6;        // 334 mod 8 = 6
      bg_line  = next_line[7:0];
      bg_fetch = (next_line < 9'd192);
      bg_last  = bg_fetch && (hc == H_LAST);
    end
  end

  logic [7:0] bg_name, bg_pat, bg_clr;

  // Graphics II address masks: R3/R4 low bits gate address lines.
  // ASSUMPTION: the pattern-table mask takes its low eight bits from the
  // color-table mask (spec ledger row G2-MASK; checked against MAME).
  wire [9:0] g2_char  = {bg_line[7:6], bg_name};
  wire [9:0] g2_cmask = {regs[3][6:0], 3'b111};
  wire [9:0] g2_pmask = {regs[4][1:0], g2_cmask[7:0]};
  wire [9:0] g2_ccode = g2_char & g2_cmask;
  wire [9:0] g2_pcode = g2_char & g2_pmask;

  wire [13:0] name_base = {regs[2][3:0], 10'd0};
  wire [13:0] pat_base  = {regs[4][2:0], 11'd0};
  logic [13:0] bg_addr;
  always_comb begin
    case (bg_step)
      3'd0: bg_addr = mode_text
          ? name_base + 14'({bg_line[7:3], 5'd0}) + 14'({bg_line[7:3], 3'd0}) + 14'(bg_col)
          : name_base + 14'({bg_line[7:3], bg_col[4:0]});
      3'd1: begin
        if (mode_text)       bg_addr = pat_base + 14'({bg_name, bg_line[2:0]});
        else if (mode_multi) bg_addr = pat_base + 14'({bg_name, bg_line[4:2]});
        else if (mode_g2)    bg_addr = {regs[4][2], g2_pcode, bg_line[2:0]};
        else                 bg_addr = pat_base + 14'({bg_name, bg_line[2:0]});
      end
      default: bg_addr = mode_g2
          ? {regs[3][7], g2_ccode, bg_line[2:0]}
          : {regs[3], 6'd0} + 14'(bg_name[7:3]);
    endcase
  end

  // Background shifter: eight (or six) pixels with two colors.
  logic [7:0] sh_pat, sh_clr;

  // ---------------------------------------------------------- sprite engine
  typedef enum logic [2:0] {SP_IDLE, SP_Y, SP_X, SP_NAME, SP_CLR, SP_P0, SP_P1} sp_t;
  sp_t sp_state;
  logic [4:0] sp_idx;
  logic [2:0] sp_count;
  logic [4:0] sp_row_raw;    // line inside the sprite, before magnification
  logic [7:0] sp_name;

  // Sprites being fetched for the next line, and those being displayed.
  logic [7:0]  nx_x [4], cur_x [4];
  logic [3:0]  nx_c [4], cur_c [4];
  logic [3:0]  nx_ec, cur_ec, nx_v, cur_v;
  logic [15:0] nx_p [4], cur_p [4];

  wire size16 = regs[1][1];
  wire mag    = regs[1][0];
  wire [5:0] sp_height = 6'd8 << ({1'b0, size16} + {1'b0, mag});
  wire [7:0] sp_row_now = next_line[7:0] - vram_rdata_i - 8'd1;
  wire [3:0] sp_row = mag ? sp_row_raw[4:1] : sp_row_raw[3:0];
  wire [13:0] sat_base = {regs[5][6:0], 7'd0};
  wire [13:0] spg_base = {regs[6][2:0], 11'd0};
  wire [7:0]  sp_nm = size16 ? {sp_name[7:2], 2'b00} : sp_name;

  logic [13:0] sp_addr;
  always_comb begin
    case (sp_state)
      SP_Y:    sp_addr = sat_base + 14'({sp_idx, 2'd0});
      SP_X:    sp_addr = sat_base + 14'({sp_idx, 2'd1});
      SP_NAME: sp_addr = sat_base + 14'({sp_idx, 2'd2});
      SP_CLR:  sp_addr = sat_base + 14'({sp_idx, 2'd3});
      SP_P0:   sp_addr = spg_base + 14'({sp_nm, 3'd0}) + 14'(sp_row);
      SP_P1:   sp_addr = spg_base + 14'({sp_nm, 3'd0}) + 14'(sp_row) + 14'd16;
      default: sp_addr = 14'd0;
    endcase
  end

  wire sp_window = (hc >= 9'd256) && (hc < 9'd328);
  wire use_sprite_addr = sp_window && (sp_state != SP_IDLE);

  // ------------------------------------------------------------ VRAM mux
  always_comb begin
    if (phase) begin
      vram_addr_o = pend_addr;
      vram_we_o   = pend && pend_we;
    end else begin
      vram_addr_o = use_sprite_addr ? sp_addr : bg_addr;
      vram_we_o   = 1'b0;
    end
    vram_wdata_o = pend_data;
  end

  // ---------------------------------------------------------------- pixels
  logic       spr_hit;
  logic [2:0] spr_n;
  logic [3:0] spr_color;

  logic [43:0] dx;                 // 11 bits per sprite, two's complement
  logic [15:0] bitn;               // pattern bit per sprite
  always_comb begin
    for (int i = 0; i < 4; i++) begin
      dx[11*i +: 11] = {2'b00, hc} - {3'b000, cur_x[i]} + (cur_ec[i] ? 11'd32 : 11'd0);
      bitn[4*i +: 4] = mag ? dx[11*i+1 +: 4] : dx[11*i +: 4];
    end
    spr_color = 4'd0;
    spr_hit   = 1'b0;
    spr_n     = 3'd0;
    for (int i = 0; i < 4; i++) begin
      if (cur_v[i] && !dx[11*i+10] && dx[11*i +: 10] < 10'(sp_height)
          && cur_p[i][4'd15 - bitn[4*i +: 4]]) begin
        spr_n = spr_n + 3'd1;
        if (!spr_hit && cur_c[i] != 4'd0) begin
          spr_hit   = 1'b1;
          spr_color = cur_c[i];
        end
      end
    end
  end

  wire text_area = (hc >= 9'd6) && (hc < 9'd246);
  logic [3:0] pix;
  always_comb begin
    pix = sh_pat[7] ? sh_clr[7:4] : sh_clr[3:0];
    if (mode_text && !text_area) pix = 4'd0;
    if (!mode_text && spr_hit) pix = spr_color;
    if (!active_o || !display_on) pix = 4'd0;
    color_o = (pix == 4'd0) ? regs[7][3:0] : pix;
  end

  assign hpos_o      = hc;
  assign vpos_o      = vc;
  assign active_o    = (hc < 9'd256) && (vc < 9'd192);
  assign pix_valid_o = phase;
  assign frame_o     = phase && (hc == H_LAST) && (vc == 9'd191);

  // ----------------------------------------------------------- sequential
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      phase <= 1'b0; hc <= 9'd0; vc <= 9'd0;
      for (int i = 0; i < 8; i++) regs[i] <= 8'd0;
      second <= 1'b0; latch <= 8'd0; addr <= 14'd0; readbuf <= 8'd0;
      pend <= 1'b0; pend_we <= 1'b0; pend_load <= 1'b0;
      pend_addr <= 14'd0; pend_data <= 8'd0;
      f_int <= 1'b0; f_5s <= 1'b0; f_coll <= 1'b0; f_num <= 5'd0;
      bg_name <= 8'd0; bg_pat <= 8'd0; bg_clr <= 8'd0;
      sh_pat <= 8'd0; sh_clr <= 8'd0; text_step <= 3'd0; text_col <= 6'd0;
      sp_state <= SP_IDLE; sp_idx <= 5'd0; sp_count <= 3'd0;
      sp_row_raw <= 5'd0; sp_name <= 8'd0;
      nx_ec <= 4'd0; cur_ec <= 4'd0; nx_v <= 4'd0; cur_v <= 4'd0;
      for (int i = 0; i < 4; i++) begin
        nx_x[i] <= 8'd0; cur_x[i] <= 8'd0; nx_c[i] <= 4'd0; cur_c[i] <= 4'd0;
        nx_p[i] <= 16'd0; cur_p[i] <= 16'd0;
      end
    end else begin
      phase <= !phase;

      // CPU VRAM slot: the access happens on the edge that ends phase 1;
      // read data arrives during the following phase 0.
      if (phase && pend) begin
        pend <= 1'b0;
        pend_load <= !pend_we;
      end
      if (!phase && pend_load) begin
        readbuf <= vram_rdata_i;
        pend_load <= 1'b0;
      end

      if (phase) begin
        // ---------------- end of pixel: capture engine data and advance
        if (use_sprite_addr) begin
          case (sp_state)
            SP_Y: begin
              if (vram_rdata_i == 8'hD0) begin
                sp_state <= SP_IDLE;
                if (!f_5s) f_num <= sp_idx;
              end else if (sp_row_now < 8'(sp_height)) begin
                if (sp_count == 3'd4) begin
                  sp_state <= SP_IDLE;
                  if (!f_5s) begin f_5s <= 1'b1; f_num <= sp_idx; end
                end else begin
                  sp_row_raw <= sp_row_now[4:0];
                  sp_state <= SP_X;
                end
              end else if (sp_idx == 5'd31) begin
                sp_state <= SP_IDLE;
                if (!f_5s) f_num <= sp_idx;
              end else begin
                sp_idx <= sp_idx + 5'd1;
              end
            end
            SP_X:    begin nx_x[sp_count[1:0]] <= vram_rdata_i; sp_state <= SP_NAME; end
            SP_NAME: begin sp_name <= vram_rdata_i; sp_state <= SP_CLR; end
            SP_CLR: begin
              nx_c[sp_count[1:0]]  <= vram_rdata_i[3:0];
              nx_ec[sp_count[1:0]] <= vram_rdata_i[7];
              sp_state <= SP_P0;
            end
            SP_P0: begin
              nx_p[sp_count[1:0]] <= {vram_rdata_i, 8'h00};
              if (size16) sp_state <= SP_P1;
              else begin
                nx_v[sp_count[1:0]] <= 1'b1;
                sp_count <= sp_count + 3'd1;
                sp_idx <= sp_idx + 5'd1;
                sp_state <= (sp_idx == 5'd31) ? SP_IDLE : SP_Y;
              end
            end
            default: begin // SP_P1
              nx_p[sp_count[1:0]][7:0] <= vram_rdata_i;
              nx_v[sp_count[1:0]] <= 1'b1;
              sp_count <= sp_count + 3'd1;
              sp_idx <= sp_idx + 5'd1;
              sp_state <= (sp_idx == 5'd31) ? SP_IDLE : SP_Y;
            end
          endcase
        end

        if (bg_fetch) begin
          case (bg_step)
            3'd0: bg_name <= vram_rdata_i;
            3'd1: bg_pat  <= vram_rdata_i;
            3'd2: bg_clr  <= vram_rdata_i;
            default: ;
          endcase
        end

        if (bg_last) begin
          if (mode_text) begin
            sh_pat <= bg_pat;
            sh_clr <= regs[7];
          end else if (mode_multi) begin
            sh_pat <= 8'hF0;
            sh_clr <= bg_pat;
          end else begin
            sh_pat <= bg_pat;
            sh_clr <= bg_clr;
          end
        end else begin
          sh_pat <= {sh_pat[6:0], 1'b0};
        end

        if (hc == H_LAST) begin
          text_step <= 3'd0; text_col <= 6'd0;
        end else if (text_step == 3'd5) begin
          text_step <= 3'd0; text_col <= text_col + 6'd1;
        end else begin
          text_step <= text_step + 3'd1;
        end

        if (active_o && display_on && !mode_text && spr_n >= 3'd2) f_coll <= 1'b1;

        // Start of the sprite window: evaluate the next line.
        if (hc == 9'd255) begin
          sp_idx <= 5'd0; sp_count <= 3'd0; nx_v <= 4'd0;
          sp_state <= (next_line < 9'd192 && display_on && !mode_text) ? SP_Y : SP_IDLE;
        end

        if (hc == H_LAST) begin
          hc <= 9'd0;
          vc <= next_line;
          cur_v <= nx_v; cur_ec <= nx_ec;
          for (int i = 0; i < 4; i++) begin
            cur_x[i] <= nx_x[i]; cur_c[i] <= nx_c[i]; cur_p[i] <= nx_p[i];
          end
        end else begin
          hc <= hc + 9'd1;
        end
      end

      // ---------------- CPU port
      if (cpu_wr_i && mode_i) begin
        if (!second) begin
          latch <= cpu_wdata_i;
          addr[7:0] <= cpu_wdata_i;
          second <= 1'b1;
        end else begin
          second <= 1'b0;
          addr[13:8] <= cpu_wdata_i[5:0];
          if (cpu_wdata_i[7]) begin
            regs[cpu_wdata_i[2:0]] <= latch;
          end else if (!cpu_wdata_i[6]) begin
            // Read setup: fetch ahead.
            pend <= 1'b1; pend_we <= 1'b0;
            pend_addr <= {cpu_wdata_i[5:0], latch};
            addr <= {cpu_wdata_i[5:0], latch} + 14'd1;
          end
        end
      end else if (cpu_wr_i) begin
        second <= 1'b0;
        pend <= 1'b1; pend_we <= 1'b1;
        pend_addr <= addr; pend_data <= cpu_wdata_i;
        readbuf <= cpu_wdata_i;
        addr <= addr + 14'd1;
      end else if (cpu_rd_i && mode_i) begin
        second <= 1'b0;
        f_int <= 1'b0; f_5s <= 1'b0; f_coll <= 1'b0;
        // ASSUMPTION: the sprite number is meaningless while 5S is clear; it
        // returns to 31 on a status read, as in MAME (ledger row STATUS-NUM).
        f_num <= 5'd31;
      end else if (cpu_rd_i) begin
        second <= 1'b0;
        pend <= 1'b1; pend_we <= 1'b0;
        pend_addr <= addr;
        addr <= addr + 14'd1;
      end

      // The frame flag wins over a simultaneous status read.
      if (frame_o) f_int <= 1'b1;
    end
  end

`ifdef FORMAL
  `include "ti_tms9918a_props.sv"
`endif
endmodule
