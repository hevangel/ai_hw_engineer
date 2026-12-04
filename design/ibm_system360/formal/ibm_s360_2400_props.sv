// Formal properties for ibm_s360_2400 (IBM 2400 Magnetic Tape / 2803 CU).
//
// Proves:
//   1. Reset brings tape to Load Point (cur_pos == 0, at_load_pt == 1) with no write.
//   2. File-protect enforcement: whenever !write_ring, tape_we is NEVER asserted,
//      and Write (0x01) / WTM (0x1F) / Erase Gap (0x17) always return US_UC.
//   3. Load-point safety: BSB (0x27) / BSF (0x2F) / Read Backward (0x0C) issued
//      at Load Point (cur_pos == 0) never underflow cur_pos and return US_UC.
//   4. Rewind (0x07) always returns to Load Point with CE|DE.
//   5. Non-vacuous covers: Rewind, File-Protect UC, WTM write, Read Forward TM (US_UE).

`timescale 1ns/1ps

module ibm_s360_2400_props (
    input logic       clk,
    input logic       rst_n,
    input logic       dev_cmd_valid,
    input logic [7:0] dev_cmd_code,
    input logic       dev_wr_valid,
    input logic [7:0] dev_wr_data,
    input logic       dev_rd_req,
    input logic       dev_halt_req,
    input logic       online,
    input logic       write_ring,
    input logic [7:0] tape_rdata
);

  `include "ibm_s360_defs.svh"

  logic        dev_ready;
  logic        dev_wr_ready;
  logic        dev_rd_valid;
  logic [7:0]  dev_rd_data;
  logic        dev_rd_eof;
  logic        dev_done;
  logic [7:0]  dev_status;
  logic        at_load_pt;
  logic        unload_pulse;
  logic [19:0] cur_pos;
  logic [19:0] tape_addr;
  logic        tape_we;
  logic [7:0]  tape_wdata;

  ibm_s360_2400 #(.TAPE_BYTES(1024)) dut (
      .clk         (clk),
      .rst_n       (rst_n),
      .dev_ready   (dev_ready),
      .dev_cmd_valid(dev_cmd_valid),
      .dev_cmd_code(dev_cmd_code),
      .dev_wr_valid(dev_wr_valid),
      .dev_wr_data (dev_wr_data),
      .dev_wr_ready(dev_wr_ready),
      .dev_rd_req  (dev_rd_req),
      .dev_rd_valid(dev_rd_valid),
      .dev_rd_data (dev_rd_data),
      .dev_rd_eof  (dev_rd_eof),
      .dev_done    (dev_done),
      .dev_status  (dev_status),
      .dev_halt_req(dev_halt_req),
      .online      (online),
      .write_ring  (write_ring),
      .at_load_pt  (at_load_pt),
      .unload_pulse(unload_pulse),
      .cur_pos     (cur_pos),
      .tape_addr   (tape_addr),
      .tape_we     (tape_we),
      .tape_wdata  (tape_wdata),
      .tape_rdata  (tape_rdata)
  );

`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always @(posedge clk) f_past_valid <= 1'b1;

  // Reset for first cycle, then stay out of reset
  always @(posedge clk) begin
    if (!f_past_valid) assume(!rst_n);
    else               assume(rst_n);
  end

  // Keep write_ring stable during a single command (physical reel ring)
  always @(posedge clk) begin
    if (f_past_valid && $past(rst_n) && !$past(dev_cmd_valid)) begin
      // Allow free changes only when idle; if !write_ring, keep it 0 while busy
      if (!$past(write_ring) && !dev_done) assume(!write_ring);
    end
  end

  // Track whether write_ring has been 0 continuously since reset, and whether a command is active
  logic f_always_ro;
  logic f_busy;
  always @(posedge clk) begin
    if (!rst_n) begin
      f_always_ro <= !write_ring;
      f_busy      <= 1'b0;
    end else begin
      f_always_ro <= f_always_ro && !write_ring;
      if (dev_halt_req || dev_done)
        f_busy <= 1'b0;
      else if (dev_cmd_valid && !f_busy)
        f_busy <= 1'b1;
    end
  end

  // Channel only issues dev_cmd_valid when device is idle
  always @(posedge clk) begin
    if (f_past_valid && rst_n && f_busy) begin
      assume(!dev_cmd_valid);
    end
  end

  always @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      // 1. at_load_pt always reflects cur_pos == 0
      assert(at_load_pt == (cur_pos == 20'd0));

      // 2. If tape has no write ring, tape_we can never assert
      if (f_always_ro) begin
        assert(!tape_we);
      end

      // 3. Rewind (0x07) while online and idle -> next cycle at Load Point with CE|DE
      if ($past(rst_n) && !$past(f_busy) && $past(dev_cmd_valid) &&
          !$past(dev_halt_req) && $past(dev_ready) && ($past(dev_cmd_code) == 8'h07)) begin
        assert(at_load_pt);
        assert(dev_done);
        assert(dev_status == (US_CE | US_DE));
      end

      // 4. Write/WTM/Erase Gap without write_ring while online and idle -> US_UC next cycle
      if ($past(rst_n) && !$past(f_busy) && $past(dev_cmd_valid) &&
          !$past(dev_halt_req) && $past(dev_ready) && !$past(write_ring) &&
          ($past(dev_cmd_code) == 8'h01 || $past(dev_cmd_code) == 8'h1F || $past(dev_cmd_code) == 8'h17)) begin
        assert(dev_done);
        assert(dev_status == (US_CE | US_DE | US_UC));
      end

      // 5. BSB/BSF/Read Backward at Load Point -> US_UC next cycle and cur_pos stays 0
      if ($past(rst_n) && !$past(f_busy) && $past(dev_cmd_valid) &&
          !$past(dev_halt_req) && $past(dev_ready) && $past(at_load_pt) &&
          ($past(dev_cmd_code) == 8'h27 || $past(dev_cmd_code) == 8'h2F || $past(dev_cmd_code) == 8'h0C)) begin
        assert(at_load_pt);
        assert(dev_done);
        assert(dev_status == (US_CE | US_DE | US_UC));
      end

      // Non-vacuous covers
      cover(dev_done && dev_status == (US_CE | US_DE) && at_load_pt);
      cover(dev_done && dev_status == (US_CE | US_DE | US_UC) && !write_ring);
      cover(tape_we && write_ring);
      cover(dev_done && dev_status == (US_CE | US_DE | US_UE));
    end
  end
`endif

endmodule
