// Xilinx XC2064 configuration controller and configuration memory.
//
// Data-sheet behavior (1986 Design Handbook pp. 1-20..1-25, Figs. 12-17; XC2000 data
// sheet pp. 2-196..2-213):
//   * power-on initialization time-out (longer in master modes), then clearing of the
//     configuration memory (about 160 internal clock cycles), RESET low delays the start,
//     the mode pins M2:M1:M0 are sampled when configuration begins;
//   * bitstream: dummy 1s, preamble code 0010, 24-bit length count, dummy bits, then 160
//     frames of a 0 start bit, 71 data bits and two or more 1 stop bits, then a postamble;
//   * a 24-bit counter counts configuration clocks from the start of configuration; when it
//     equals the length count (LC) with the memory full, start-up runs over the next three
//     configuration clocks (1986 Design Handbook pp. 1-20, 1-24..1-25, 2-129): at LC+1 the
//     internal logic becomes active from its reset state, at LC+2 the I/O becomes active
//     (HDC/LDC released), and at LC+3 DONE/PROG is released; if the memory is not full at LC
//     the counter continues through another full count;
//   * daisy chain: preamble and length count are passed to DOUT, DOUT is held High while
//     the device loads its own frames, later data passes through to DOUT; data is taken
//     on rising CCLK edges and DOUT changes on falling edges;
//   * RESET low during configuration aborts and clears; a High-to-Low transition on
//     DONE/PROG after configuration confirmed over three consecutive sampling cycles starts
//     reconfiguration; PWRDWN low resets storage, three-states outputs and reads inputs High,
//     and DONE stays Low for two internal clocks after PWRDWN returns High.
// Modeling conventions (spec section 5): `clk` is a model reference clock standing in for
// the internal sampling oscillator; pins are sampled through two-flop synchronizers, so
// slave/peripheral strobes must be held for at least three `clk` periods. Time-outs are
// shortened by parameters. Readback is modeled per spec section 4.4 and A16.

module xc2064_config
#(
  parameter int POR_CYCLES      = 64,   // initialization time-out, non-master modes
  parameter int MASTER_POR_MULT = 4,    // master-mode time-out multiplier (60-140 vs 15-35 ms)
  parameter int MASTER_CCLK_DIV = 4     // clk periods per master CCLK half period
)(
  input  logic                clk,
  input  logic                por_n,        // model of the internal power-on reset
  // pins
  input  logic                pwrdwn_n,
  input  logic                reset_n,
  input  logic                m0,
  input  logic                m1,
  input  logic                m2,
  input  logic                done_in,      // level sensed on DONE/PROG
  input  logic                route_settled, // interconnect labels have converged (spec 9)
  input  logic                rb_en,        // readback enabled (configuration option)
  input  logic                rb_once,      // readback only once after configuration
  input  logic                cclk_in,
  input  logic                din,          // DIN / D0
  input  logic [7:0]          d_in,         // parallel D7..D0
  input  logic                cs0_n,
  input  logic                cs1_n,
  input  logic                cs2,
  input  logic                wrt_n,
  output logic                cclk_out,
  output logic                cclk_oe,
  output logic                dout,
  output logic [15:0]         addr,
  output logic                addr_oe,      // master parallel address and RCLK enable
  output logic                rclk,
  output logic                cfg_pins_oe,  // HDC/LDC/DOUT driven (configuration phase)
  output logic                done_drive_low,
  // internal
  output logic [xc2064_pkg::CFG_BITS-1:0] cfg,
  output logic                gsr,
  output logic                gts,
  output logic                pd,
  output logic                operating,
  output logic                clearing,     // configuration memory being cleared
  output logic                rdata,        // M1/RDATA readback data
  output logic                rdata_oe,
  output logic                rb_active,
  output logic [2:0]          mode,
  output logic                mem_full,
  output logic [xc2064_pkg::LEN_BITS-1:0] length_count,
  output logic [xc2064_pkg::LEN_BITS-1:0] clk_count
);


  // ---------------------------------------------------------------- synchronizers
  logic [1:0] s_cclk, s_din, s_reset, s_done, s_pwr, s_cs0, s_cs1, s_cs2, s_wrt, s_m0, s_m1, s_m2;
  logic [7:0] s_d0, s_d1;
  logic cclk_s, din_s, reset_s, done_s, pwr_s, cs0_s, cs1_s, cs2_s, wrt_s;

  always_ff @(posedge clk or negedge por_n) begin
    if (!por_n) begin
      {s_cclk, s_din, s_reset, s_done, s_pwr} <= '1;
      {s_cs0, s_cs1, s_cs2, s_wrt, s_m0, s_m1, s_m2} <= '1;
      s_d0 <= '1;
      s_d1 <= '1;
    end else begin
      s_cclk  <= {s_cclk[0], cclk_in};
      s_din   <= {s_din[0], din};
      s_reset <= {s_reset[0], reset_n};
      s_done  <= {s_done[0], done_in};
      s_pwr   <= {s_pwr[0], pwrdwn_n};
      s_cs0   <= {s_cs0[0], cs0_n};
      s_cs1   <= {s_cs1[0], cs1_n};
      s_cs2   <= {s_cs2[0], cs2};
      s_wrt   <= {s_wrt[0], wrt_n};
      s_m0    <= {s_m0[0], m0};
      s_m1    <= {s_m1[0], m1};
      s_m2    <= {s_m2[0], m2};
      s_d0    <= d_in;
      s_d1    <= s_d0;
    end
  end

  assign cclk_s  = s_cclk[1];
  assign din_s   = s_din[1];
  assign reset_s = s_reset[1];
  assign done_s  = s_done[1];
  assign pwr_s   = s_pwr[1];
  assign cs0_s   = s_cs0[1];
  assign cs1_s   = s_cs1[1];
  assign cs2_s   = s_cs2[1];
  assign wrt_s   = s_wrt[1];

  // ---------------------------------------------------------------- state
  typedef enum logic [2:0] {S_POR, S_CLEAR, S_WAIT, S_CONFIG, S_OPERATE} state_t;
  typedef enum logic [2:0] {P_PRE, P_CODE, P_LEN, P_WAIT, P_FRAME, P_FULL} pstate_t;

  state_t                      state;
  pstate_t                     pstate;
  logic [xc2064_pkg::FRAMES-1:0][xc2064_pkg::FRAME_BITS-1:0] mem;
  logic [7:0]                  frame_cnt;     // also the clear pointer
  logic [6:0]                  bit_cnt;
  logic [xc2064_pkg::FRAME_BITS-2:0]       shreg;
  logic [xc2064_pkg::LEN_BITS-1:0]         len_q, cnt_q;
  logic [2:0]                  stage;         // 0 loading, 1 LC matched, 2 logic active, 3 I/O active, 4 operating
  logic                        logic_act, io_act;
  logic [19:0]                 por_cnt;
  logic [1:0]                  rst_low_cnt;
  logic [1:0]                  pd_hold;
  logic                        prog_armed;
  logic [1:0]                  prog_low_cnt;
  logic                        last_bit, pass_bit;
  // CCLK generation / edge detection
  logic                        cclk_prev, cclk_int;
  logic [7:0]                  div_cnt;
  logic                        wr_prev, wr_fall_d, d0_cap;
  logic [2:0]                  byte_pos;
  logic [7:0]                  byte_q;
  logic                        ce_rise, ce_fall, bit_in;

  assign cfg          = mem;
  assign mem_full     = (pstate == P_FULL);
  assign length_count = len_q;
  assign clk_count    = cnt_q;
  assign operating    = (state == S_OPERATE);
  assign clearing     = (state == S_POR) || (state == S_CLEAR);

  wire is_master   = (mode == xc2064_pkg::MODE_MASTER_SERIAL) || (mode == xc2064_pkg::MODE_MASTER_LOW) ||
                     (mode == xc2064_pkg::MODE_MASTER_HIGH);
  wire is_parallel = (mode == xc2064_pkg::MODE_MASTER_LOW) || (mode == xc2064_pkg::MODE_MASTER_HIGH);
  wire is_periph   = (mode == xc2064_pkg::MODE_PERIPHERAL);
  wire wr_active   = ~cs0_s & ~cs1_s & cs2_s & ~wrt_s;
  wire master_div_end = (div_cnt == 8'(MASTER_CCLK_DIV - 1));
  wire live_master = ~s_m0[1];                     // all master modes have M0 = 0
  wire [19:0] por_limit = live_master ? 20'(POR_CYCLES * MASTER_POR_MULT) : 20'(POR_CYCLES);

  // Configuration-clock events, only while configuring.
  always_comb begin
    ce_rise = 1'b0;
    ce_fall = 1'b0;
    bit_in  = din_s;
    if (state == S_CONFIG) begin
      if (is_master) begin
        ce_rise = master_div_end & ~cclk_int;
        ce_fall = master_div_end &  cclk_int;
        if (is_parallel) bit_in = (byte_pos == 3'd0) ? s_d1[0] : byte_q[byte_pos];
      end else if (is_periph) begin
        ce_rise = wr_prev & ~wr_active;          // removal of the write assertion
        ce_fall = wr_fall_d;
        bit_in  = d0_cap;
      end else begin
        ce_rise = cclk_s & ~cclk_prev;
        ce_fall = ~cclk_s & cclk_prev;
      end
    end
  end

  wire [xc2064_pkg::LEN_BITS-1:0] cnt_next = cnt_q + 1'b1;
  wire                hdr_phase = (pstate == P_PRE) || (pstate == P_CODE) || (pstate == P_LEN);

  always_ff @(posedge clk or negedge por_n) begin
    if (!por_n) begin
      state        <= S_POR;
      pstate       <= P_PRE;
      for (int f = 0; f < xc2064_pkg::FRAMES; f++) mem[f] <= '1;
      frame_cnt    <= '0;
      bit_cnt      <= '0;
      shreg        <= '0;
      len_q        <= '0;
      cnt_q        <= '0;
      stage        <= 3'd0;
      logic_act    <= 1'b0;
      io_act       <= 1'b0;
      por_cnt      <= '0;
      rst_low_cnt  <= '0;
      pd_hold      <= '0;
      prog_armed   <= 1'b0;
      prog_low_cnt <= '0;
      last_bit     <= 1'b1;
      pass_bit     <= 1'b1;
      dout         <= 1'b1;
      cclk_prev    <= 1'b1;
      cclk_int     <= 1'b1;
      div_cnt      <= '0;
      wr_prev      <= 1'b0;
      wr_fall_d    <= 1'b0;
      d0_cap       <= 1'b1;
      byte_pos     <= '0;
      byte_q       <= '1;
      addr         <= '0;
      mode         <= xc2064_pkg::MODE_SLAVE;
    end else begin
      cclk_prev <= cclk_s;
      wr_prev   <= wr_active;
      wr_fall_d <= ce_rise & is_periph;
      if (wr_active) d0_cap <= din_s;

      // Master CCLK divider runs only while configuring.
      if (state == S_CONFIG && is_master) begin
        div_cnt <= master_div_end ? '0 : div_cnt + 1'b1;
        if (master_div_end) cclk_int <= ~cclk_int;
      end else if ((state == S_CONFIG || state == S_OPERATE) && is_periph) begin
        // CCLK output: Low for three clocks after each write so that DOUT (updated one
        // clock after the write) is stable before the rising edge seen by a slave.
        if (ce_rise) begin
          cclk_int <= 1'b0;
          div_cnt  <= 8'd2;
        end else if (div_cnt != 0) begin
          div_cnt  <= div_cnt - 1'b1;
        end else begin
          cclk_int <= 1'b1;
        end
      end else begin
        div_cnt  <= '0;
        cclk_int <= 1'b1;
      end

      if (ce_fall) dout <= pass_bit ? last_bit : 1'b1;

      unique case (state)
        S_POR: begin
          por_cnt <= por_cnt + 1'b1;
          if (por_cnt >= por_limit) begin
            state     <= S_CLEAR;
            frame_cnt <= '0;
          end
        end

        S_CLEAR: begin
          mem[frame_cnt] <= '1;                  // ASSUMPTION A8: cleared cells hold 1
          frame_cnt <= frame_cnt + 1'b1;
          if (frame_cnt == 8'(xc2064_pkg::FRAMES - 1)) state <= S_WAIT;
        end

        S_WAIT: begin
          dout <= 1'b1;
          if (reset_s) begin
            mode        <= {s_m2[1], s_m1[1], s_m0[1]};
            state       <= S_CONFIG;
            pstate      <= P_PRE;
            frame_cnt   <= '0;
            bit_cnt     <= '0;
            len_q       <= '0;
            cnt_q       <= '0;
            stage       <= 3'd0;
            rst_low_cnt <= '0;
            byte_pos    <= '0;
            addr        <= ({s_m2[1], s_m1[1], s_m0[1]} == xc2064_pkg::MODE_MASTER_HIGH) ? 16'hFFFF : 16'h0000;
          end
        end

        S_CONFIG: begin
          rst_low_cnt <= reset_s ? 2'd0 : (rst_low_cnt == 2'd3 ? 2'd3 : rst_low_cnt + 1'b1);
          if (rst_low_cnt == 2'd2 && !reset_s) begin
            // RESET held Low for three internal cycles: abort and clear.
            state     <= S_CLEAR;
            frame_cnt <= '0;
            logic_act <= 1'b0;
            io_act    <= 1'b0;
          end else if (ce_rise) begin
            cnt_q    <= cnt_next;
            last_bit <= bit_in;
            pass_bit <= hdr_phase || (pstate == P_FULL);
            if (is_parallel) begin
              if (byte_pos == 3'd0) byte_q <= s_d1;
              byte_pos <= byte_pos + 1'b1;
              if (byte_pos == 3'd7)
                addr <= (mode == xc2064_pkg::MODE_MASTER_HIGH) ? addr - 1'b1 : addr + 1'b1;
            end
            unique case (pstate)
              P_PRE:   if (!bit_in) begin pstate <= P_CODE; bit_cnt <= '0; end
              P_CODE: begin
                // ASSUMPTION A9: a bit that breaks the 0010 code restarts the search and is discarded.
                if (bit_in != (bit_cnt == 7'd1)) pstate <= P_PRE;
                else if (bit_cnt == 7'd2) begin pstate <= P_LEN; bit_cnt <= '0; end
                else bit_cnt <= bit_cnt + 1'b1;
              end
              P_LEN: begin
                len_q <= {len_q[xc2064_pkg::LEN_BITS-2:0], bit_in};
                if (bit_cnt == 7'(xc2064_pkg::LEN_BITS - 1)) pstate <= P_WAIT;
                bit_cnt <= (bit_cnt == 7'(xc2064_pkg::LEN_BITS - 1)) ? '0 : bit_cnt + 1'b1;
              end
              P_WAIT:  if (!bit_in) begin pstate <= P_FRAME; bit_cnt <= '0; end
              P_FRAME: begin
                if (bit_cnt == 7'(xc2064_pkg::FRAME_BITS - 1)) begin
                  mem[frame_cnt] <= {bit_in, shreg};
                  frame_cnt      <= frame_cnt + 1'b1;
                  pstate         <= (frame_cnt == 8'(xc2064_pkg::FRAMES - 1)) ? P_FULL : P_WAIT;
                  bit_cnt        <= '0;
                end else begin
                  shreg[bit_cnt] <= bit_in;
                  bit_cnt <= bit_cnt + 1'b1;
                end
              end
              default: ;
            endcase
            // Synchronous start-up: length-count match at LC with memory full, then
            // LC+1 logic active, LC+2 I/O active (HDC/LDC released), LC+3 DONE released.
            unique case (stage)
              3'd0: if (pstate == P_FULL && route_settled && cnt_next == len_q) begin
                      stage <= 3'd1;
                    end
              3'd1: begin stage <= 3'd2; logic_act <= 1'b1; end
              3'd2: begin stage <= 3'd3; io_act <= 1'b1; end
              3'd3: begin
                      stage        <= 3'd4;
                      state        <= S_OPERATE;
                      prog_armed   <= 1'b0;
                      prog_low_cnt <= 2'd0;
                    end
              default: ;
            endcase
          end
        end

        S_OPERATE: begin
          if (!pwr_s) begin
            pd_hold      <= 2'd2;
            prog_armed   <= 1'b0;
            prog_low_cnt <= 2'd0;
          end else if (pd_hold != 2'd0) begin
            pd_hold      <= pd_hold - 1'b1;
            prog_armed   <= 1'b0;
            prog_low_cnt <= 2'd0;
          end else if (done_s) begin
            prog_armed   <= 1'b1;
            prog_low_cnt <= 2'd0;
          end else if (prog_armed) begin
            // High-to-Low on DONE/PROG confirmed over three consecutive internal sampling
            // cycles (1986 Handbook p. 1-26). ASSUMPTION A19: reprogram-enable option bit
            // is not decoded; reprogram requests are always honoured.
            if (prog_low_cnt == 2'd2) begin
              state        <= S_CLEAR;
              frame_cnt    <= '0;
              logic_act    <= 1'b0;
              io_act       <= 1'b0;
              prog_armed   <= 1'b0;
              prog_low_cnt <= 2'd0;
            end else begin
              prog_low_cnt <= prog_low_cnt + 1'b1;
            end
          end
        end

        default: state <= S_POR;
      endcase
    end
  end

  // ---------------------------------------------------------------- readback
  // 1986 Design Handbook pp. 1-25/1-30 and application brief "Reading Back LCA Configuration
  // Programs" (pp. 2-129..2-131): a Low-to-High transition on M0/RTRIG after configuration
  // (DONE High) starts a readback; CCLK (input) then clocks the data out on M1/RDATA: a dummy
  // clock cycle, two dummy bits, each 71-bit frame in loading order followed by a 0 stop bit
  // and, except after the last frame, a 1 start bit; then RDATA is three-stated. The data are
  // the stored cells, i.e. the complement of the programming bits. Options: on command, once,
  // never. ASSUMPTION A16 (spec section 7): the dummy clock is the first CCLK rising edge after
  // the trigger, the dummy bits follow the second and third, and frame bit 0 the fourth; the
  // storage-element and IOB-input states that the device inserts at unused positions are not
  // modeled (positions undocumented): those positions return their stored value.
  typedef enum logic [2:0] {RB_IDLE, RB_DCLK, RB_DUMMY, RB_DATA, RB_STOP, RB_START} rbstate_t;
  rbstate_t                    rb_state;
  logic                        m0_prev, rb_used;
  logic [1:0]                  rb_dcnt;
  logic [7:0]                  rb_frame;
  logic [6:0]                  rb_pos;
  logic [xc2064_pkg::FRAME_BITS-1:0] rb_sh;
  wire                         rb_edge = cclk_s & ~cclk_prev;
  // One read port: the frame that the next start of a frame loads (column select).
  wire [7:0]                   rb_next = (rb_state == RB_DUMMY) ? 8'd0 : rb_frame + 1'b1;
  wire [xc2064_pkg::FRAME_BITS-1:0] rb_word = ~mem[rb_next];
  wire                         rb_trig = (state == S_OPERATE) && s_m0[1] && !m0_prev && done_s && !pd &&
                                         rb_en && !(rb_once && rb_used) && (rb_state == RB_IDLE);

  always_ff @(posedge clk or negedge por_n) begin
    if (!por_n) begin
      rb_state  <= RB_IDLE;
      m0_prev   <= 1'b1;
      rb_used   <= 1'b0;
      rb_dcnt   <= '0;
      rb_frame  <= '0;
      rb_pos    <= '0;
      rb_sh     <= '0;
      rdata     <= 1'b1;
    end else begin
      m0_prev <= s_m0[1];
      if (state != S_OPERATE) begin
        rb_state <= RB_IDLE;
        if (state == S_WAIT) rb_used <= 1'b0;   // a new configuration re-arms "once"
      end else if (rb_trig) begin
        rb_state <= RB_DCLK;
        rb_used  <= 1'b1;
        rdata    <= 1'b1;
      end else if (rb_edge) begin
        unique case (rb_state)
          RB_DCLK:  begin rb_state <= RB_DUMMY; rb_dcnt <= '0; end   // dummy clock cycle
          RB_DUMMY: if (rb_dcnt != 2'd2) begin                     // two dummy bits
                      rb_dcnt <= rb_dcnt + 1'b1;
                      rdata   <= 1'b1;
                    end else begin
                      rb_state <= RB_DATA;
                      rb_frame <= '0;
                      rb_pos   <= 7'd1;
                      rb_sh    <= rb_word;
                      rdata    <= rb_word[0];
                    end
          RB_DATA:  if (rb_pos == 7'(xc2064_pkg::FRAME_BITS)) begin
                      rb_state <= RB_STOP;
                      rdata    <= 1'b0;
                    end else begin
                      rdata  <= rb_sh[rb_pos];
                      rb_pos <= rb_pos + 1'b1;
                    end
          RB_STOP:  if (rb_frame == 8'(xc2064_pkg::FRAMES - 1)) begin
                      rb_state <= RB_IDLE;             // last stop bit has been read
                    end else begin
                      rb_state <= RB_START;
                      rdata    <= 1'b1;
                    end
          RB_START: begin
                      rb_state <= RB_DATA;
                      rb_frame <= rb_next;
                      rb_pos   <= 7'd1;
                      rb_sh    <= rb_word;
                      rdata    <= rb_word[0];
                    end
          default: ;
        endcase
      end
    end
  end

  // Gated with the operating state: a reprogram ends a readback in the same clock.
  assign rb_active = (rb_state != RB_IDLE) && (state == S_OPERATE);
  assign rdata_oe  = rb_active;

  // ASSUMPTION A21: PWRDWN Low during configuration is ignored (active only while operating).
  assign pd             = (state == S_OPERATE) && !pwr_s;
  assign gsr            = ~logic_act | pd | ((state == S_OPERATE) & ~reset_n);
  assign gts            = ~io_act | pd;
  assign cfg_pins_oe    = ~io_act;
  assign done_drive_low = (state != S_OPERATE) || pd || (pd_hold != 2'd0);
  // In peripheral mode the CCLK pulse of the final write completes after DONE so that a
  // daisy-chained slave receives every configuration clock.
  assign cclk_oe        = ((state == S_CONFIG) && (is_master || is_periph)) ||
                          ((state == S_OPERATE) && is_periph && !cclk_int);
  assign cclk_out       = cclk_int;
  assign addr_oe        = (state == S_CONFIG) && is_parallel && !io_act;
  assign rclk           = (byte_pos == 3'd7) && ~cclk_int;

`ifdef FORMAL
  // ------------------------------------------------------------------ properties
  // Invariants proved by k-induction (formal/xc2064.sby task cfg_prove) and reachability
  // covers from the post-clear wait state (task cfg_cover).
  logic f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;

`ifndef XC2064_COVER_FROM_WAIT
  // Base case: the device starts in its internal power-on reset.
  always_comb if (!f_past_valid) assume (!por_n);
`endif

  always_comb begin
    if (por_n) begin
      // Start-up order: I/O never active before the internal logic, DONE only when operating.
      if (io_act) assert (logic_act);
      if (!done_drive_low) assert (state == S_OPERATE);
      if (state == S_OPERATE) begin
        assert (pstate == P_FULL);
        assert (logic_act && io_act);
        assert (stage == 3'd4);
      end
      if (state == S_POR || state == S_CLEAR || state == S_WAIT) assert (!logic_act && !io_act);
      if (state == S_CONFIG) begin
        // The start-up sequence only begins once every frame has been written.
        if (stage != 3'd0) assert (pstate == P_FULL);
        assert (stage < 3'd4);
        assert (logic_act == (stage >= 3'd2));
        assert (io_act == (stage == 3'd3));
        if (pstate != P_FULL) assert (frame_cnt < 8'(xc2064_pkg::FRAMES));
        else assert (frame_cnt == 8'(xc2064_pkg::FRAMES));
      end
      // Readback only while operating; RDATA is driven only during a readback.
      if (rdata_oe) assert (state == S_OPERATE && rb_active);
      if (state != S_OPERATE) assert (!rdata_oe);
      if (rb_state == RB_DATA) assert (rb_pos >= 7'd1 && rb_pos <= 7'(xc2064_pkg::FRAME_BITS));
      if (pstate == P_CODE)  assert (bit_cnt < 7'd3);
      if (pstate == P_LEN)   assert (bit_cnt < 7'(xc2064_pkg::LEN_BITS));
      if (pstate == P_FRAME) assert (bit_cnt < 7'(xc2064_pkg::FRAME_BITS));
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && por_n && $past(por_n)) begin
      // DOUT is High while this device loads its own frames.
      if ($past(ce_fall) && !$past(pass_bit)) assert (dout);
      // Every configuration clock in the configuration state advances the length counter.
      if ($past(state) == S_CONFIG && $past(ce_rise) && !($past(rst_low_cnt) == 2'd2 && !$past(reset_s)))
        assert (cnt_q == $past(cnt_q) + 1'b1);
    end
  end

`ifdef XC2064_COVER_FROM_WAIT
  // Cover runs start in the wait state reached after initialization and clearing.
  always_ff @(posedge clk) begin
    assume (por_n);
    if (!f_past_valid) begin
      assume (state == S_WAIT && pstate == P_PRE && !logic_act && !io_act && stage == 3'd0);
      assume (div_cnt == 8'd0 && cclk_int && byte_pos == 3'd0 && rst_low_cnt == 2'd0);
    end
    cover (state == S_CONFIG && pstate == P_LEN);                       // preamble code found
    cover (state == S_CONFIG && pstate == P_WAIT && len_q == 24'd5);    // length loaded
    cover (state == S_CONFIG && pstate == P_FRAME);                     // frame start bit taken
    cover (f_past_valid && $past(state) == S_CONFIG && state == S_CLEAR); // RESET abort
    cover (f_past_valid && $past(ce_fall) && $past(pass_bit) && !dout);  // header passed to DOUT
  end
`endif
`endif

endmodule
