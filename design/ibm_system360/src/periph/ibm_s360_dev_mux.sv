// IBM System/360 Channel Device Multiplexer (M14).
//
// Connects N pluggable peripheral controllers onto the single channel device
// adapter bus of ibm_s360_cpu / ibm_s360_channel. Decodes the 11-bit
// {channel[2:0], unit[7:0]} address, derives io_chan_present[6:0], and routes
// command, byte-stream, status, and halt signals cleanly to the selected unit.

`ifndef IBM_S360_DEV_MUX_SV
`define IBM_S360_DEV_MUX_SV

`timescale 1ns/1ps

module ibm_s360_dev_mux #(
    parameter int N_DEVS = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    // Channel-side bus (connects directly to ibm_s360_cpu)
    output logic [6:0]  io_chan_present,
    output logic        io_dev_present,
    output logic        io_dev_ready,
    input  logic [10:0] io_dev_addr,
    input  logic        io_cmd_valid,
    input  logic [7:0]  io_cmd_code,
    input  logic        io_wr_valid,
    input  logic [7:0]  io_wr_data,
    output logic        io_wr_ready,
    input  logic        io_rd_req,
    output logic        io_rd_valid,
    output logic [7:0]  io_rd_data,
    output logic        io_rd_eof,
    output logic        io_dev_done,
    output logic [7:0]  io_dev_status,
    input  logic        io_halt_req,

    // Per-device arrays (index 0 .. N_DEVS-1)
    input  logic [N_DEVS-1:0]        dev_en,
    input  logic [N_DEVS*11-1:0]     dev_addr_cfg,
    input  logic [N_DEVS-1:0]        dev_ready,
    output logic [N_DEVS-1:0]        dev_cmd_valid,
    output logic [7:0]               dev_cmd_code,
    output logic [N_DEVS-1:0]        dev_wr_valid,
    output logic [7:0]               dev_wr_data,
    input  logic [N_DEVS-1:0]        dev_wr_ready,
    output logic [N_DEVS-1:0]        dev_rd_req,
    input  logic [N_DEVS-1:0]        dev_rd_valid,
    input  logic [N_DEVS*8-1:0]      dev_rd_data,
    input  logic [N_DEVS-1:0]        dev_rd_eof,
    input  logic [N_DEVS-1:0]        dev_done,
    input  logic [N_DEVS*8-1:0]      dev_status,
    output logic [N_DEVS-1:0]        dev_halt_req
);

  logic [N_DEVS-1:0] addr_hit;
  logic [N_DEVS-1:0] active_q;

  // Address match and channel-presence bitmap
  always_comb begin
    io_chan_present = 7'd0;
    addr_hit        = '0;
    for (int i = 0; i < N_DEVS; i++) begin
      logic [10:0] cfg_a;
      cfg_a = dev_addr_cfg[i*11 +: 11];
      if (dev_en[i]) begin
        if (cfg_a[10:8] < 3'd7) begin
          io_chan_present[cfg_a[10:8]] = 1'b1;
        end
        if (io_dev_addr == cfg_a) begin
          addr_hit[i] = 1'b1;
        end
      end
    end
  end

  // Latch active device on io_cmd_valid; clear on completion or halt.
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      active_q <= '0;
    end else if (io_halt_req) begin
      active_q <= '0;
    end else if (io_cmd_valid) begin
      active_q <= addr_hit;
    end else if ((active_q & dev_done) != '0) begin
      active_q <= '0;
    end
  end

  // Combinational routing
  always_comb begin
    io_dev_present = (addr_hit != '0);
    io_dev_ready   = ((addr_hit & dev_ready) != '0);
    dev_cmd_valid  = io_cmd_valid ? addr_hit : '0;
    dev_cmd_code   = io_cmd_code;
    dev_wr_valid   = io_wr_valid ? active_q : '0;
    dev_wr_data    = io_wr_data;
    dev_rd_req     = io_rd_req ? active_q : '0;
    dev_halt_req   = io_halt_req ? (active_q | addr_hit) : '0;

    io_wr_ready   = 1'b0;
    io_rd_valid   = 1'b0;
    io_rd_data    = 8'd0;
    io_rd_eof     = 1'b0;
    io_dev_done   = 1'b0;
    io_dev_status = 8'd0;
    for (int i = 0; i < N_DEVS; i++) begin
      if (active_q[i]) begin
        io_wr_ready   = dev_wr_ready[i];
        io_rd_valid   = dev_rd_valid[i];
        io_rd_data    = dev_rd_data[i*8 +: 8];
        io_rd_eof     = dev_rd_eof[i];
        io_dev_done   = dev_done[i];
        io_dev_status = dev_status[i*8 +: 8];
      end
    end
  end

endmodule

`endif
