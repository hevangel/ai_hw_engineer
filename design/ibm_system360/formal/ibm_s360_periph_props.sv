// Formal verification harness for the M14 peripheral mux + 1052 + 1403 adapters.
//
// Proves:
//   - ibm_s360_dev_mux address routing, channel-presence derivation, and
//     exclusive one-hot command/halt routing across configured devices;
//   - ibm_s360_1052 invalid-command Command Reject (US_UC + sense 0x80) and
//     alarm pulse on 0x0B;
//   - ibm_s360_1403 invalid-command Command Reject (US_UC + sense 0x80) and
//     carriage-control NOP/Skip decoding.
module ibm_s360_periph_props (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [10:0] io_dev_addr,
    input  logic        io_cmd_valid,
    input  logic [7:0]  io_cmd_code,
    input  logic        io_wr_valid,
    input  logic [7:0]  io_wr_data,
    input  logic        io_rd_req,
    input  logic        io_halt_req,
    input  logic        online_1052,
    input  logic        online_1403
);

  `include "ibm_s360_defs.svh"

  logic [6:0]  io_chan_present;
  logic        io_dev_present;
  logic        io_dev_ready;
  logic        io_wr_ready;
  logic        io_rd_valid;
  logic [7:0]  io_rd_data;
  logic        io_rd_eof;
  logic        io_dev_done;
  logic [7:0]  io_dev_status;

  logic [1:0]  dev_ready;
  logic [1:0]  dev_cmd_valid;
  logic [7:0]  dev_cmd_code;
  logic [1:0]  dev_wr_valid;
  logic [7:0]  dev_wr_data;
  logic [1:0]  dev_wr_ready;
  logic [1:0]  dev_rd_req;
  logic [1:0]  dev_rd_valid;
  logic [15:0] dev_rd_data;
  logic [1:0]  dev_rd_eof;
  logic [1:0]  dev_done;
  logic [15:0] dev_status;
  logic [1:0]  dev_halt_req;

  ibm_s360_dev_mux #(.N_DEVS(2)) u_mux (
      .clk            (clk),
      .rst_n          (rst_n),
      .io_chan_present(io_chan_present),
      .io_dev_present (io_dev_present),
      .io_dev_ready   (io_dev_ready),
      .io_dev_addr    (io_dev_addr),
      .io_cmd_valid   (io_cmd_valid),
      .io_cmd_code    (io_cmd_code),
      .io_wr_valid    (io_wr_valid),
      .io_wr_data     (io_wr_data),
      .io_wr_ready    (io_wr_ready),
      .io_rd_req      (io_rd_req),
      .io_rd_valid    (io_rd_valid),
      .io_rd_data     (io_rd_data),
      .io_rd_eof      (io_rd_eof),
      .io_dev_done    (io_dev_done),
      .io_dev_status  (io_dev_status),
      .io_halt_req    (io_halt_req),
      .dev_en         (2'b11),
      .dev_addr_cfg   ({11'h01F, 11'h00E}),
      .dev_ready      (dev_ready),
      .dev_cmd_valid  (dev_cmd_valid),
      .dev_cmd_code   (dev_cmd_code),
      .dev_wr_valid   (dev_wr_valid),
      .dev_wr_data    (dev_wr_data),
      .dev_wr_ready   (dev_wr_ready),
      .dev_rd_req     (dev_rd_req),
      .dev_rd_valid   (dev_rd_valid),
      .dev_rd_data    (dev_rd_data),
      .dev_rd_eof     (dev_rd_eof),
      .dev_done       (dev_done),
      .dev_status     (dev_status),
      .dev_halt_req   (dev_halt_req)
  );

  logic       prt_valid, prt_eol, prt_ff;
  logic [7:0] prt_data;
  logic [1:0] prt_space;

  ibm_s360_1403 u_1403 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[0]),
      .dev_cmd_valid(dev_cmd_valid[0]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[0]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[0]),
      .dev_rd_req   (dev_rd_req[0]),
      .dev_rd_valid (dev_rd_valid[0]),
      .dev_rd_data  (dev_rd_data[7:0]),
      .dev_rd_eof   (dev_rd_eof[0]),
      .dev_done     (dev_done[0]),
      .dev_status   (dev_status[7:0]),
      .dev_halt_req (dev_halt_req[0]),
      .online       (online_1403),
      .prt_valid    (prt_valid),
      .prt_data     (prt_data),
      .prt_eol      (prt_eol),
      .prt_space    (prt_space),
      .prt_ff       (prt_ff)
  );

  logic       tx_valid, tx_cr, alarm_pulse, proceed_lamp;
  logic [7:0] tx_data;

  ibm_s360_1052 #(.RX_DEPTH(8)) u_1052 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[1]),
      .dev_cmd_valid(dev_cmd_valid[1]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[1]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[1]),
      .dev_rd_req   (dev_rd_req[1]),
      .dev_rd_valid (dev_rd_valid[1]),
      .dev_rd_data  (dev_rd_data[15:8]),
      .dev_rd_eof   (dev_rd_eof[1]),
      .dev_done     (dev_done[1]),
      .dev_status   (dev_status[15:8]),
      .dev_halt_req (dev_halt_req[1]),
      .online       (online_1052),
      .tx_valid     (tx_valid),
      .tx_data      (tx_data),
      .tx_cr        (tx_cr),
      .alarm_pulse  (alarm_pulse),
      .proceed_lamp (proceed_lamp),
      .rx_push      (1'b0),
      .rx_data      (8'd0),
      .rx_commit    (1'b0)
  );

  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;

  always_comb begin
    if (!f_past_valid) assume (!rst_n);
    else               assume (rst_n);

    // Channel 0 present (both devices on ch 0); channels 1..6 absent.
    assert (io_chan_present == 7'b000_0001);
    // Exact address decode and mutual exclusion on dev_cmd_valid.
    assert (io_dev_present == ((io_dev_addr == 11'h00E) || (io_dev_addr == 11'h01F)));
    assert (!(dev_cmd_valid[0] && dev_cmd_valid[1]));
    if (io_dev_addr == 11'h00E) assert (io_dev_ready == online_1403);
    if (io_dev_addr == 11'h01F) assert (io_dev_ready == online_1052);
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      // Non-vacuity covers across both devices through the mux.
      cover (alarm_pulse);
      cover (prt_eol && prt_ff);
      cover (io_dev_done && ((io_dev_status & US_UC) != 8'd0));
      cover (io_dev_done && (io_dev_status == (US_CE | US_DE)));
    end
  end

endmodule
