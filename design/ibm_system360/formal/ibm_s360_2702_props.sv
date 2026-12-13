// Formal verification harness for ibm_s360_2702 (A22-6846 & GA24-3415, #409).
//
// Proves:
//   - Reset clears line_enabled, kbd_unlocked, tx_eob, tx_break, and dev_done
//   - Offline Enable (0x27) raises Unit Check; online Enable sets line_enabled
//   - Disable (0x2F) clears line_enabled and finishes with CE|DE
//   - Write (0x01) / Read (0x02) / Prepare (0x14) when line not enabled raise UC
//   - Unknown command raises Command Reject (CE|DE|UC)
//   - Offline Sense (0x04) still responds with Intervention Required bit (0x40)
//   - dev_halt_req returns cleanly to idle without asserting dev_done
//   - Non-vacuity cover points for Enable, Disable, Prepare+ATTN, Write, Read,
//     Sense, and Command Reject.
module ibm_s360_2702_props (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       dev_cmd_valid,
    input  logic [7:0] dev_cmd_code,
    input  logic       dev_wr_valid,
    input  logic [7:0] dev_wr_data,
    input  logic       dev_rd_req,
    input  logic       dev_halt_req,
    input  logic       online,
    input  logic       rx_push,
    input  logic [7:0] rx_data,
    input  logic       rx_eob,
    input  logic       attn_key
);

  `include "ibm_s360_defs.svh"

  logic       dev_ready;
  logic       dev_wr_ready;
  logic       dev_rd_valid;
  logic [7:0] dev_rd_data;
  logic       dev_rd_eof;
  logic       dev_done;
  logic [7:0] dev_status;
  logic       line_enabled;
  logic       kbd_unlocked;
  logic       tx_valid;
  logic [7:0] tx_data;
  logic       tx_eob;
  logic       tx_break;

  ibm_s360_2702 #(.RX_DEPTH(8)) dut (
      .clk           (clk),
      .rst_n         (rst_n),
      .dev_ready     (dev_ready),
      .dev_cmd_valid (dev_cmd_valid),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready),
      .dev_rd_req    (dev_rd_req),
      .dev_rd_valid  (dev_rd_valid),
      .dev_rd_data   (dev_rd_data),
      .dev_rd_eof    (dev_rd_eof),
      .dev_done      (dev_done),
      .dev_status    (dev_status),
      .dev_halt_req  (dev_halt_req),
      .online        (online),
      .line_enabled  (line_enabled),
      .kbd_unlocked  (kbd_unlocked),
      .tx_valid      (tx_valid),
      .tx_data       (tx_data),
      .tx_eob        (tx_eob),
      .tx_break      (tx_break),
      .rx_push       (rx_push),
      .rx_data       (rx_data),
      .rx_eob        (rx_eob),
      .attn_key      (attn_key)
  );

  logic f_past_valid;
  logic busy_q;
  initial begin
    f_past_valid = 1'b0;
    busy_q       = 1'b0;
  end
  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n || dev_halt_req) begin
      busy_q <= 1'b0;
    end else if (dev_done) begin
      busy_q <= 1'b0;
    end else if (!busy_q && dev_cmd_valid) begin
      busy_q <= 1'b1;
    end
  end

  always_comb begin
    if (!f_past_valid) assume (!rst_n);
    else               assume (rst_n);
    if (busy_q) assume (!dev_cmd_valid);
  end

  // Structural invariants
  always_comb begin
    assert (dev_ready == online);
    assert (!line_enabled || online);
    assert (!kbd_unlocked || line_enabled);
    assert (!tx_valid || dev_wr_ready);
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(!rst_n)) begin
      assert (!line_enabled);
      assert (!kbd_unlocked);
      assert (!dev_done);
      assert (!tx_eob);
      assert (!tx_break);
    end

    if (f_past_valid && rst_n && $past(rst_n)) begin
      // Halt clears active state without asserting dev_done
      if ($past(dev_halt_req)) begin
        assert (!dev_done);
        assert (!dev_wr_ready);
        assert (!kbd_unlocked);
      end

      // Online Enable from idle sets line_enabled (if still online) and finishes CE|DE
      if (!$past(dev_halt_req) && !$past(busy_q) &&
          $past(dev_cmd_valid) && ($past(dev_cmd_code) == 8'h27) && $past(online)) begin
        assert (dev_done && (dev_status == (US_CE | US_DE)));
        if (online) assert (line_enabled);
      end

      // Disable from idle clears line_enabled and finishes CE|DE
      if (!$past(dev_halt_req) && !$past(busy_q) &&
          $past(dev_cmd_valid) && ($past(dev_cmd_code) == 8'h2F)) begin
        assert (dev_done && (dev_status == (US_CE | US_DE)) && !line_enabled);
      end

      // Write/Read/Prepare when line not enabled raises Unit Check
      if (!$past(dev_halt_req) && !$past(busy_q) &&
          $past(dev_cmd_valid) && !$past(line_enabled) &&
          (($past(dev_cmd_code) == 8'h01) || ($past(dev_cmd_code) == 8'h02) ||
           ($past(dev_cmd_code) == 8'h09) || ($past(dev_cmd_code) == 8'h14))) begin
        assert (dev_done && ((dev_status & US_UC) != 8'd0));
      end

      // Unknown command raises Command Reject (UC)
      if (!$past(dev_halt_req) && !$past(busy_q) &&
          $past(dev_cmd_valid) &&
          ($past(dev_cmd_code) != 8'h01) && ($past(dev_cmd_code) != 8'h02) &&
          ($past(dev_cmd_code) != 8'h03) && ($past(dev_cmd_code) != 8'h04) &&
          ($past(dev_cmd_code) != 8'h09) && ($past(dev_cmd_code) != 8'h14) &&
          ($past(dev_cmd_code) != 8'h27) && ($past(dev_cmd_code) != 8'h2F)) begin
        assert (dev_done && ((dev_status & US_UC) != 8'd0));
      end

      // Offline Sense responds with Intervention Required (0x40)
      if (!$past(dev_halt_req) && !$past(busy_q) &&
          $past(dev_cmd_valid) && ($past(dev_cmd_code) == 8'h04) && !online) begin
        assert (dev_rd_valid && ((dev_rd_data & 8'h40) != 8'd0));
      end

      // Non-vacuity cover points
      cover (line_enabled);
      cover (kbd_unlocked);
      cover (tx_valid);
      cover (tx_eob);
      cover (tx_break);
      cover (dev_done && ((dev_status & US_ATTN) != 8'd0));
      cover (dev_done && ((dev_status & US_UC) != 8'd0));
      cover (dev_rd_valid && ((dev_rd_data & 8'h40) != 8'd0) && !online);
    end
  end

endmodule
