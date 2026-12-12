`timescale 1ns/1ps
// KE11-A extended arithmetic element (Unibus 177300-177316), the option
// First Edition UNIX uses for multiply, divide and shifts. A write to DIV,
// MUL, NOR, LSH or ASH starts the operation; AC, MQ, SC and the status
// register SR hold the result. Register behaviour, including the divide
// overflow path and the status bits, follows SIMH pdp11_ke.c.
//
// ASSUMPTION A12: every operation completes within the bus write that
// starts it (SIMH completes it at once), so the CPU never sees a KE11 that
// is still busy. The real KE11-A stretched the bus cycle while it stepped;
// the arithmetic here is combinational.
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
    output logic        hit_o
);
  localparam logic [7:0] SR_C = 8'o001, SR_SXT = 8'o002, SR_Z = 8'o004,
                         SR_MQZ = 8'o010, SR_ACZ = 8'o020, SR_ACM1 = 8'o040,
                         SR_N = 8'o100, SR_NXV = 8'o200;

  logic [15:0] ac_q, mq_q;
  logic [5:0]  sc_q;
  logic [7:0]  srs_q;                   // static bits: NXV, N, C

  assign hit_o = (addr_i[15:4] == 12'(16'o177300 >> 4));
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
  // sign-extended to 16 bits where the operation does so.
  wire [15:0] opw = byte_i ? {{8{wdata_i[7]}}, wdata_i[7:0]} : wdata_i;

  // ---------------------------------------------------------------- divide
  logic signed [31:0] dvd, dvr, quo;
  /* verilator lint_off UNUSEDSIGNAL */
  logic signed [31:0] rem;            // only the low half is the remainder
  /* verilator lint_on UNUSEDSIGNAL */
  logic [31:0] absd, absr;
  logic        div_fail;
  logic [15:0] dv_ac, dv_mq;
  logic [5:0]  dv_sc;
  logic [7:0]  dv_sr;
  logic [16:0] f_ac;
  logic        f_sign;
  always_comb begin
    dvd = $signed({ac_q, mq_q});
    dvr = $signed({{16{opw[15]}}, opw});
    absd = dvd[31] ? 32'(-dvd) : 32'(dvd);
    absr = dvr[31] ? 32'(-dvr) : 32'(dvr);
    div_fail = (absd >> 16) >= absr;
    quo = div_fail ? 32'sd0 : dvd / dvr;
    rem = div_fail ? 32'sd0 : dvd % dvr;
    dv_sr = 8'd0;
    f_sign = !(ac_q[15] ^ opw[15]);
    f_ac = {ac_q, mq_q[15]};
    if (div_fail) begin
      // One step of the hardware's divide, then stop (SIMH's account).
      f_ac = f_sign ? (f_ac - {1'b0, opw}) : (f_ac + {1'b0, opw});
      dv_ac = f_ac[15:0];
      dv_mq = {mq_q[14:0], f_sign};
      if (!(dv_ac[15] ^ opw[15])) dv_sr |= SR_C;
      dv_sc = 6'd15;
      dv_sr |= SR_NXV;
    end else begin
      dv_sc = 6'd0;
      dv_mq = quo[15:0];
      dv_ac = rem[15:0];
      if ((quo > 32'sd32767) || (quo < -32'sd32768)) dv_sr |= SR_NXV;
    end
    if (dv_mq[15]) dv_sr ^= (SR_N | SR_NXV);
  end

  // ---------------------------------------------------------------- multiply
  logic signed [31:0] prod;
  assign prod = $signed({{16{mq_q[15]}}, mq_q}) * $signed({{16{opw[15]}}, opw});

  // ---------------------------------------------------------------- normalize
  logic [15:0] nr_ac, nr_mq;
  logic [5:0]  nr_sc;
  logic        nr_stop;
  always_comb begin
    nr_ac = ac_q; nr_mq = mq_q; nr_sc = 6'd0; nr_stop = 1'b0;
    for (int i = 0; i < 31; i++) begin
      if (!nr_stop) begin
        if (((nr_ac == 16'o140000) && (nr_mq == 16'd0)) || (nr_ac[15] ^ nr_ac[14]))
          nr_stop = 1'b1;
        else begin
          nr_ac = {nr_ac[14:0], nr_mq[15]};
          nr_mq = {nr_mq[14:0], 1'b0};
          nr_sc = nr_sc + 6'd1;
        end
      end
    end
  end

  // ---------------------------------------------------------------- shifts
  // Count n = data<5:0>: 1-31 shift left, 32-63 shift right by 64-n.
  logic [5:0]  n;
  logic [31:0] t32;
  logic [63:0] ext;
  logic [31:0] sout_l, sout_a;
  logic [7:0]  lsh_sr, ash_sr;
  logic [31:0] lsh_res, ash_res;
  logic [5:0]  rn;
  always_comb begin
    n = wdata_i[5:0];
    t32 = {ac_q, mq_q};
    ext = {{32{ac_q[15]}}, t32};
    rn = 6'd0 - n;                      // 64 - n for n in 32..63
    sout_l = 32'd0; sout_a = 32'd0;
    // logical
    lsh_sr = 8'd0;
    lsh_res = t32;
    if (n != 6'd0) begin
      if (n < 6'd32) begin
        sout_l = 32'(ext >> (32 - 32'(n)));        // bits shifted out, sign-extended
        lsh_res = t32 << n;
        if (sout_l != (lsh_res[31] ? 32'hFFFF_FFFF : 32'd0)) lsh_sr |= SR_NXV;
        if (sout_l[0]) lsh_sr |= SR_C;
      end else begin
        if (ext[63 - 32'(n)]) lsh_sr |= SR_C;
        lsh_res = (n != 6'd32) ? (t32 >> rn) : 32'd0;
      end
    end
    if (lsh_res[31]) lsh_sr ^= (SR_N | SR_NXV);
    // arithmetic
    ash_sr = 8'd0;
    ash_res = t32;
    if (n != 6'd0) begin
      if (n < 6'd32) begin
        sout_a = 32'(ext >> (31 - 32'(n)));
        ash_res = (t32 & 32'h8000_0000) | ((t32 << n) & 32'h7FFF_FFFF);
        if (sout_a != (ash_res[31] ? 32'hFFFF_FFFF : 32'd0)) ash_sr |= SR_NXV;
        if (sout_a[0]) ash_sr |= SR_C;
      end else begin
        if (ext[63 - 32'(n)]) ash_sr |= SR_C;
        ash_res = (n != 6'd32) ? 32'($signed(ext) >>> rn) : {32{ac_q[15]}};
      end
    end
    if (ash_res[31]) ash_sr ^= (SR_N | SR_NXV);
  end

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      ac_q <= 16'd0; mq_q <= 16'd0; sc_q <= 6'd0; srs_q <= 8'd0;
    end else if (bus_reset_i) begin
      ac_q <= 16'd0; mq_q <= 16'd0; sc_q <= 6'd0; srs_q <= 8'd0;
    end else if (we_i && hit_o) begin
      unique case (reg_sel)
        4'o00: begin ac_q <= dv_ac; mq_q <= dv_mq; sc_q <= dv_sc; srs_q <= dv_sr; end
        4'o02: ac_q <= opw;
        4'o03: ac_q <= {wdata_i[7:0], ac_q[7:0]};
        4'o04: begin mq_q <= opw; ac_q <= {16{opw[15]}}; end
        4'o05: begin
          mq_q <= {wdata_i[7:0], mq_q[7:0]};
          ac_q <= {16{wdata_i[7]}};
        end
        4'o06: begin
          sc_q <= 6'd0;
          ac_q <= prod[31:16]; mq_q <= prod[15:0];
          srs_q <= prod[31] ? (SR_N | SR_NXV) : 8'd0;
        end
        4'o10: if (!byte_i) begin
          srs_q <= wdata_i[15:8] & (SR_NXV | SR_N | SR_C);
          sc_q <= wdata_i[5:0];
        end
        4'o12: begin
          sc_q <= nr_sc; ac_q <= nr_ac; mq_q <= nr_mq;
          srs_q <= nr_ac[15] ? (SR_N | SR_NXV) : 8'd0;
        end
        4'o14: begin
          sc_q <= 6'd0; srs_q <= lsh_sr;
          ac_q <= lsh_res[31:16]; mq_q <= lsh_res[15:0];
        end
        4'o16: begin
          sc_q <= 6'd0; srs_q <= ash_sr;
          ac_q <= ash_res[31:16]; mq_q <= ash_res[15:0];
        end
        default: ;
      endcase
    end
  end

endmodule

`endif
