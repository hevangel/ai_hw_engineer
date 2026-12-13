`timescale 1ns/1ps
// KE11-A extended arithmetic element (Unibus 177300-177316), the option
// First Edition UNIX uses for multiply, divide and shifts. A write to DIV,
// MUL, NOR, LSH or ASH starts the operation; AC, MQ, SC and the status
// register SR hold the result. Register results, including the divide
// overflow path and the status bits, follow SIMH pdp11_ke.c.
//
// The unit works the way the 1970 KE11-A did: one bit per step. AC and MQ
// form a 32-bit shift register, X holds the operand, and one 17-bit
// adder/subtractor serves every step:
//   DIV  16 restoring steps on magnitudes, one quotient bit each, after an
//        overflow check through the adder; signed operands are made
//        positive first and the quotient and remainder signs fixed after.
//        An overflowing divide takes one hardware step and stops with
//        SC = 15, which is what SIMH reports.
//   MUL  16 Booth steps (add, subtract or neither, then an arithmetic
//        right shift of AC:MQ), signed.
//   NOR  one left shift per step until AC<15> != AC<14>, at most 31; SC
//        counts the shifts.
//   LSH  one bit position per step, left (count 1-31) or right
//   ASH  (count 32-63, 64 - count places); the last bit out is C and the
//        overflow test is accumulated step by step.
// A divide takes up to 21 steps, a shift up to 33.
//
// ASSUMPTION A12: while it steps the unit holds the processor (hold_o), as
// the KE11-A stretched the Unibus cycle that started it. The processor
// therefore never sees a partial result and no instruction or device count
// passes during the operation, so the instruction stream matches SIMH,
// which completes the operation at once.
`ifndef PDP11_KE11_SV
`define PDP11_KE11_SV

module pdp11_ke11 (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        bus_reset_i,
    input  logic [15:0] addr_i,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,        // byte writes: the byte in [7:0]
    output logic [15:0] rdata_o,
    output logic        hit_o,
    output logic        hold_o          // stepping: processor clock held
);
  localparam logic [7:0] SR_C = 8'o001, SR_SXT = 8'o002, SR_Z = 8'o004,
                         SR_MQZ = 8'o010, SR_ACZ = 8'o020, SR_ACM1 = 8'o040,
                         SR_N = 8'o100, SR_NXV = 8'o200;

  typedef enum logic [3:0] {
    S_IDLE,
    S_DABS,     // X <- |X|
    S_DCHK,     // overflow check: |dividend| >> 16 >= |divisor| ?
    S_DFAIL,    // overflow: one divide step, then stop
    S_DNEGL,    // negate the dividend, low half
    S_DNEGH,    //   and high half
    S_DSTEP,    // 16 quotient bits
    S_DQFIX,    // quotient sign
    S_DRFIX,    // remainder sign, status
    S_MSTEP,    // 16 Booth steps
    S_NSTEP,    // normalize
    S_SHIFT     // LSH / ASH, one place per step
  } state_t;

  state_t      st;
  logic [15:0] ac_q, mq_q;
  logic        a16_q;                   // AC sign extension during MUL
  logic [5:0]  sc_q;
  logic [7:0]  srs_q;                   // static bits: NXV, N, C
  logic [16:0] x_q;                     // operand, 17 bits
  logic [4:0]  cnt_q;                   // steps left (DIV, MUL), less one
  logic [5:0]  shn_q;                   // shift places left
  logic        ds_q, vs_q;              // dividend and divisor signs
  logic        cy_q;                    // carry between the halves; Booth q-1
  logic        sh_left_q, sh_ash_q;
  logic        sh_c_q, sh_v_q;          // last bit out, overflow seen

  assign hit_o = (addr_i[15:4] == 12'(16'o177300 >> 4));
  // st changes only just after a rising clock edge, while the clock is
  // high, so the processor's gated clock cannot see a decode glitch.
  assign hold_o = (st != S_IDLE);
  wire [3:0] reg_sel = addr_i[3:0];

  // Dynamic status bits from AC and MQ (SIMH ke_set_SR).
  function automatic logic [7:0] dyn(input logic [15:0] ac, input logic [15:0] mq);
    dyn = 8'd0;
    if (mq == 16'd0) dyn |= SR_MQZ;
    if (ac == 16'd0) begin
      dyn |= SR_ACZ;
      if (!mq[15]) dyn |= SR_SXT;
      if (mq == 16'd0) dyn |= SR_Z;
    end
    if (ac == 16'hFFFF) begin
      dyn |= SR_ACM1;
      if (mq[15]) dyn |= SR_SXT;
    end
  endfunction

  wire [7:0] sr_now = srs_q | dyn(ac_q, mq_q);

  always_comb begin
    rdata_o = 16'd0;
    unique case (reg_sel)
      4'o02:   rdata_o = ac_q;
      4'o04:   rdata_o = mq_q;
      4'o12:   rdata_o = {10'd0, sc_q};
      4'o10:   rdata_o = {sr_now, 2'd0, sc_q};
      default: rdata_o = 16'd0;
    endcase
  end

  // Operand as SIMH sees it: a byte write to an even register is the byte,
  // sign-extended to 16 bits.
  wire [15:0] opw = byte_i ? {{8{wdata_i[7]}}, wdata_i[7:0]} : wdata_i;

  // ---------------------------------------------------------------- adder
  // The one adder: sum = a + (sub ? ~b : b) + cin, 17 bits.
  logic [16:0] add_a, add_b, sum;
  logic        add_sub, add_cin;
  always_comb begin
    add_a = 17'd0; add_b = x_q; add_sub = 1'b0; add_cin = 1'b0;
    unique case (st)
      S_DABS:  begin add_a = 17'd0; add_sub = 1'b1; add_cin = 1'b1; end   // 0 - X
      S_DCHK:  begin
        add_a = {1'b0, ac_q};
        add_sub = !ds_q;                                // ds ? AC + X : AC - X
        add_cin = !ds_q;
      end
      S_DFAIL: begin
        add_a = {ac_q, mq_q[15]};
        add_sub = !ac_q[15];                            // toward zero (SIMH step)
        add_cin = !ac_q[15];
      end
      S_DNEGL: begin add_a = 17'd0; add_b = {1'b0, mq_q}; add_sub = 1'b1; add_cin = 1'b1; end
      S_DNEGH: begin add_a = 17'd0; add_b = {1'b0, ~ac_q}; add_cin = cy_q; end
      S_DSTEP: begin add_a = {ac_q, mq_q[15]}; add_sub = 1'b1; add_cin = 1'b1; end
      S_DQFIX: begin add_a = 17'd0; add_b = {1'b0, mq_q}; add_sub = 1'b1; add_cin = 1'b1; end
      S_DRFIX: begin add_a = 17'd0; add_b = {1'b0, ac_q}; add_sub = 1'b1; add_cin = 1'b1; end
      S_MSTEP: begin
        add_a = {a16_q, ac_q};
        add_sub = mq_q[0];                              // 10: subtract, 01: add
        add_cin = mq_q[0];
      end
      default: ;
    endcase
    sum = add_a + (add_sub ? ~add_b : add_b) + {16'd0, add_cin};
  end

  // Overflow check (S_DCHK): AC - |X| does not borrow when the dividend is
  // positive; for a negative one |dividend| >> 16 = ~AC + (MQ == 0), so the
  // test is AC + |X| <= 0177777 + (MQ == 0).
  wire div_fail = ds_q ? (!sum[16] || (mq_q == 16'd0 && sum == 17'h10000)) : !sum[16];

  // Status from a final 32-bit result: N and NXV complemented when negative.
  function automatic logic [7:0] fin_sr(input logic [7:0] sr, input logic neg);
    fin_sr = neg ? (sr ^ (SR_N | SR_NXV)) : sr;
  endfunction

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      st <= S_IDLE;
      ac_q <= 16'd0; mq_q <= 16'd0; a16_q <= 1'b0; sc_q <= 6'd0; srs_q <= 8'd0;
      x_q <= 17'd0; cnt_q <= 5'd0; shn_q <= 6'd0; ds_q <= 1'b0; vs_q <= 1'b0;
      cy_q <= 1'b0; sh_left_q <= 1'b0; sh_ash_q <= 1'b0; sh_c_q <= 1'b0; sh_v_q <= 1'b0;
    end else if (bus_reset_i) begin
      // INIT reaches the unit only between instructions, never while it steps.
      st <= S_IDLE;
      ac_q <= 16'd0; mq_q <= 16'd0; sc_q <= 6'd0; srs_q <= 8'd0;
    end else begin
      unique case (st)
        S_IDLE: if (we_i && hit_o) begin
          unique case (reg_sel)
            4'o00: begin                                // DIV
              x_q <= {opw[15], opw};
              ds_q <= ac_q[15];
              vs_q <= opw[15];
              st <= S_DABS;
            end
            4'o02: ac_q <= opw;
            4'o03: ac_q <= {wdata_i[7:0], ac_q[7:0]};
            4'o04: begin mq_q <= opw; ac_q <= {16{opw[15]}}; end
            4'o05: begin
              mq_q <= {wdata_i[7:0], mq_q[7:0]};
              ac_q <= {16{wdata_i[7]}};
            end
            4'o06: begin                                // MUL
              x_q <= {opw[15], opw};
              ac_q <= 16'd0; a16_q <= 1'b0; cy_q <= 1'b0;
              cnt_q <= 5'd15;
              st <= S_MSTEP;
            end
            4'o10: if (!byte_i) begin
              srs_q <= wdata_i[15:8] & (SR_NXV | SR_N | SR_C);
              sc_q <= wdata_i[5:0];
            end
            4'o12: begin                                // NOR
              sc_q <= 6'd0;
              st <= S_NSTEP;
            end
            4'o14, 4'o16: begin                         // LSH, ASH
              sc_q <= 6'd0;
              sh_ash_q <= reg_sel[1];
              sh_c_q <= 1'b0; sh_v_q <= 1'b0;
              if (wdata_i[5:0] == 6'd0) begin
                srs_q <= fin_sr(8'd0, ac_q[15]);        // no shift
              end else begin
                sh_left_q <= !wdata_i[5];
                shn_q <= wdata_i[5] ? (6'd0 - wdata_i[5:0]) : wdata_i[5:0];
                st <= S_SHIFT;
              end
            end
            default: ;
          endcase
        end

        // ------------------------------------------------------------ DIV
        S_DABS: begin
          if (vs_q) x_q <= sum;
          st <= S_DCHK;
        end
        S_DCHK: begin
          if (div_fail) st <= S_DFAIL;
          else if (ds_q) st <= S_DNEGL;
          else begin cnt_q <= 5'd15; st <= S_DSTEP; end
        end
        S_DFAIL: begin
          // SIMH: AC'MQ shifted left, AC -/+ divisor toward zero, the new
          // MQ<0> = 1 if the signs matched; C if AC and divisor now agree.
          logic sgn;
          logic [7:0] sr;
          sgn = !(ac_q[15] ^ vs_q);
          ac_q <= sum[15:0];
          mq_q <= {mq_q[14:0], sgn};
          sc_q <= 6'd15;
          sr = SR_NXV;
          if (!(sum[15] ^ vs_q)) sr |= SR_C;
          srs_q <= fin_sr(sr, mq_q[14]);
          st <= S_IDLE;
        end
        S_DNEGL: begin
          mq_q <= sum[15:0];
          cy_q <= (mq_q == 16'd0);
          st <= S_DNEGH;
        end
        S_DNEGH: begin
          ac_q <= sum[15:0];
          cnt_q <= 5'd15;
          st <= S_DSTEP;
        end
        S_DSTEP: begin
          // Restoring step: AC'MQ << 1; subtract |X| if it fits.
          if (!sum[16]) ac_q <= sum[15:0];
          else ac_q <= {ac_q[14:0], mq_q[15]};
          mq_q <= {mq_q[14:0], !sum[16]};
          cnt_q <= cnt_q - 5'd1;
          if (cnt_q == 5'd0) st <= S_DQFIX;
        end
        S_DQFIX: begin
          // |quotient| < 65536; it must fit in 16 bits signed.
          logic neg;
          neg = ds_q ^ vs_q;
          if (neg) mq_q <= sum[15:0];
          srs_q <= (mq_q[15] && (!neg || mq_q[14:0] != 15'd0)) ? SR_NXV : 8'd0;
          st <= S_DRFIX;
        end
        S_DRFIX: begin
          if (ds_q) ac_q <= sum[15:0];                  // remainder takes the dividend's sign
          sc_q <= 6'd0;
          srs_q <= fin_sr(srs_q, mq_q[15]);
          st <= S_IDLE;
        end

        // ------------------------------------------------------------ MUL
        S_MSTEP: begin
          // Booth on (MQ<0>, q-1): 10 subtract X, 01 add X, then shift
          // A'MQ'q-1 right one place, arithmetically.
          logic [16:0] a;
          a = (mq_q[0] ^ cy_q) ? sum : {a16_q, ac_q};
          cy_q <= mq_q[0];
          mq_q <= {a[0], mq_q[15:1]};
          ac_q <= a[16:1];
          a16_q <= a[16];
          cnt_q <= cnt_q - 5'd1;
          if (cnt_q == 5'd0) begin
            srs_q <= a[16] ? (SR_N | SR_NXV) : 8'd0;    // product sign
            sc_q <= 6'd0;
            st <= S_IDLE;
          end
        end

        // ------------------------------------------------------------ NOR
        S_NSTEP: begin
          if (sc_q == 6'd31 || (ac_q == 16'o140000 && mq_q == 16'd0) || (ac_q[15] ^ ac_q[14])) begin
            srs_q <= ac_q[15] ? (SR_N | SR_NXV) : 8'd0;
            st <= S_IDLE;
          end else begin
            ac_q <= {ac_q[14:0], mq_q[15]};
            mq_q <= {mq_q[14:0], 1'b0};
            sc_q <= sc_q + 6'd1;
          end
        end

        // ------------------------------------------------------------ LSH, ASH
        S_SHIFT: begin
          logic [31:0] t, r;
          logic c, v, last;
          t = {ac_q, mq_q};
          c = sh_c_q; v = sh_v_q;
          if (sh_left_q && !sh_ash_q) begin             // LSH left
            c = t[31];
            if (t[31] != t[30]) v = 1'b1;
            r = {t[30:0], 1'b0};
          end else if (sh_left_q) begin                 // ASH left: sign stays
            c = t[30];
            if (t[30] != t[31]) v = 1'b1;
            r = {t[31], t[29:0], 1'b0};
          end else begin                                // right
            c = t[0];
            r = {sh_ash_q ? t[31] : 1'b0, t[31:1]};
          end
          ac_q <= r[31:16];
          mq_q <= r[15:0];
          sh_c_q <= c; sh_v_q <= v;
          last = (shn_q == 6'd1);
          shn_q <= shn_q - 6'd1;
          if (last) begin
            srs_q <= fin_sr((c ? SR_C : 8'd0) | (v ? SR_NXV : 8'd0), r[31]);
            st <= S_IDLE;
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule

`endif
