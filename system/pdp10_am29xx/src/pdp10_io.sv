`timescale 1ns/1ps
// KA10 I/O bus devices other than the processor's own APR and PI:
//   120 CTY  console teletype (SIMH kx10_cty.c)
//
// Device numbers are the 7-bit field of an I/O instruction (bits 3-9), i.e.
// the octal device code divided by 4. Timing uses SIMH's time base: one
// count per executed instruction, per effective-address step and per core
// reference (the microcode raises count_i where SIMH decrements
// sim_interval). A device completion falls due a fixed number of counts
// after it starts.
`ifndef PDP10_IO_SV
`define PDP10_IO_SV

module pdp10_io #(
    parameter int CTY_WAIT = 10000
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [2:0]  op_i,
    input  logic [6:0]  dev_i,
    input  logic [35:0] wdata_i,
    output logic [35:0] rdata_o,
    output logic [6:0]  pi_o,
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    input  logic        tape_valid_i,
    input  logic [7:0]  tape_data_i,
    output logic        tape_pop_o,
    output logic [7:0]  punch_data_o,
    output logic        punch_stb_o,
    input  logic        tty_fast_i,     // front panel: 100-count teletype
    input  logic [1:0]  count_i
);

  `include "pdp10_defs.svh"

  localparam logic [6:0] DEV_CTY = 7'o024;

  // CTY status bits (CONI).
  logic [2:0]  cty_pia;
  logic        tel_rdy, tel_bsy, key_rdy, key_bsy, key_tst, cty_irq;
  logic [6:0]  tel_data;
  logic [7:0]  key_data;
  logic [31:0] now_q, tel_due;

  wire cty = (dev_i == DEV_CTY);

  always_comb begin
    rdata_o = 36'd0;
    if (cty) begin
      if (op_i == IOF_DATAI) rdata_o = {28'd0, 1'b0, key_data[6:0]};
      else rdata_o = {24'd0, key_tst, 4'd0, key_bsy, key_rdy, tel_bsy, tel_rdy, cty_pia};
    end
  end

  always_comb begin
    pi_o = 7'd0;
    if (cty_irq && cty_pia != 3'd0) pi_o[7 - cty_pia] = 1'b1;
  end

  assign tape_pop_o = 1'b0;
  assign punch_data_o = 8'd0;
  assign punch_stb_o = 1'b0;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      cty_pia <= 3'd0; tel_rdy <= 1'b0; tel_bsy <= 1'b0; key_rdy <= 1'b0;
      key_bsy <= 1'b0; key_tst <= 1'b0; cty_irq <= 1'b0; tel_data <= 7'd0;
      key_data <= 8'd0; now_q <= 32'd0; tel_due <= 32'd0;
      tty_stb_o <= 1'b0; tty_data_o <= 8'd0; kbd_pop_o <= 1'b0;
    end else begin
      tty_stb_o <= 1'b0;
      kbd_pop_o <= 1'b0;
      now_q <= now_q + 32'(count_i);

      // Output completion.
      if (tel_bsy && now_q >= tel_due) begin
        if (tel_data != 7'd0) begin
          tty_data_o <= {1'b0, tel_data};
          tty_stb_o <= 1'b1;
        end
        tel_bsy <= 1'b0;
        tel_rdy <= 1'b1;
        cty_irq <= 1'b1;
      end
      // Keyboard: the host presents a character; it becomes ready when the
      // previous one has been read.
      if (kbd_valid_i && !key_rdy && !kbd_pop_o) begin
        key_data <= kbd_data_i;
        key_rdy <= 1'b1;
        cty_irq <= 1'b1;
        kbd_pop_o <= 1'b1;
      end

      if (cty) begin
        unique case (op_i)
          IOF_CONO: begin
            logic tr, tb, kr, kb;
            cty_pia <= wdata_i[2:0];
            tr = tel_rdy & ~wdata_i[7];
            tb = tel_bsy & ~wdata_i[8];
            kr = key_rdy & ~wdata_i[9];
            kb = key_bsy & ~wdata_i[10];
            tr = tr | wdata_i[3];
            tb = tb | wdata_i[4];
            kr = kr | wdata_i[5];
            kb = kb | wdata_i[6];
            key_tst <= key_tst | wdata_i[11];
            tel_rdy <= tr; tel_bsy <= tb; key_rdy <= kr; key_bsy <= kb;
            cty_irq <= tr | kr;
          end
          IOF_DATAI: begin
            key_rdy <= 1'b0;
            if (!tel_rdy) cty_irq <= 1'b0;
          end
          IOF_DATAO: begin
            tel_data <= wdata_i[6:0];
            tel_rdy <= 1'b0;
            tel_bsy <= 1'b1;
            if (!key_rdy) cty_irq <= 1'b0;
            tel_due <= now_q + (tty_fast_i ? 32'd100 : 32'(CTY_WAIT));
          end
          default: ;
        endcase
      end
    end
  end

endmodule

`endif
