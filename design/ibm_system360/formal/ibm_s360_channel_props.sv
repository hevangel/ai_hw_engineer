// Formal verification harness for ibm_s360_channel (A22-6821-7 pp. 75-107).
//
// Proves architectural contracts for SIO/TIO/HIO/TCH condition codes and CSW
// generation, CAW alignment/reserved-bit program check, channel protection
// enforcement (never write storage on ch_mem_prot_err), IPL start/error
// handling, and non-vacuity covers across channel operations.
module ibm_s360_channel_props (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        cpu_req,
    input  logic [1:0]  cpu_op,
    input  logic [10:0] cpu_io_addr,
    input  logic [31:0] cpu_caw,
    input  logic        ipl_start,
    input  logic [10:0] ipl_addr,
    input  logic        io_int_ack,
    input  logic [31:0] ch_mem_rdata,
    input  logic        ch_mem_prot_err,
    input  logic [6:0]  io_chan_present,
    input  logic        io_dev_present,
    input  logic        io_dev_ready,
    input  logic        io_wr_ready,
    input  logic        io_rd_valid,
    input  logic [7:0]  io_rd_data,
    input  logic        io_rd_eof,
    input  logic        io_dev_done,
    input  logic [7:0]  io_dev_status
);

  `include "ibm_s360_defs.svh"

  localparam logic [23:0] MEM_SIZE = 24'h01_0000;

  logic        cpu_done;
  logic [1:0]  cpu_cc;
  logic        cpu_store_csw;
  logic [63:0] cpu_csw;
  logic        ipl_done;
  logic        ipl_err;
  logic        io_int_pending;
  logic [10:0] io_int_addr;
  logic [63:0] io_int_csw;
  logic        ch_mem_req;
  logic [23:0] ch_mem_addr;
  logic        ch_mem_we;
  logic        ch_mem_is_write;
  logic [31:0] ch_mem_wdata;
  logic [3:0]  ch_mem_wbe;
  logic [3:0]  ch_mem_key;
  logic [10:0] io_dev_addr;
  logic        io_cmd_valid;
  logic [7:0]  io_cmd_code;
  logic        io_wr_valid;
  logic [7:0]  io_wr_data;
  logic        io_rd_req;
  logic        io_halt_req;
  logic        busy;

  ibm_s360_channel #(
      .MEM_SIZE_BYTES(MEM_SIZE)
  ) dut (
      .clk            (clk),
      .rst_n          (rst_n),
      .cpu_req        (cpu_req),
      .cpu_op         (cpu_op),
      .cpu_io_addr    (cpu_io_addr),
      .cpu_caw        (cpu_caw),
      .cpu_done       (cpu_done),
      .cpu_cc         (cpu_cc),
      .cpu_store_csw  (cpu_store_csw),
      .cpu_csw        (cpu_csw),
      .ipl_start      (ipl_start),
      .ipl_addr       (ipl_addr),
      .ipl_done       (ipl_done),
      .ipl_err        (ipl_err),
      .io_int_pending (io_int_pending),
      .io_int_addr    (io_int_addr),
      .io_int_csw     (io_int_csw),
      .io_int_ack     (io_int_ack),
      .ch_mem_req     (ch_mem_req),
      .ch_mem_addr    (ch_mem_addr),
      .ch_mem_we      (ch_mem_we),
      .ch_mem_is_write(ch_mem_is_write),
      .ch_mem_wdata   (ch_mem_wdata),
      .ch_mem_wbe     (ch_mem_wbe),
      .ch_mem_key     (ch_mem_key),
      .ch_mem_rdata   (ch_mem_rdata),
      .ch_mem_prot_err(ch_mem_prot_err),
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
      .busy           (busy)
  );

  logic f_past_valid;
  logic cpu_wait_q;
  initial begin
    f_past_valid = 1'b0;
    cpu_wait_q   = 1'b0;
  end
  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      cpu_wait_q <= 1'b0;
    end else if (cpu_req) begin
      cpu_wait_q <= 1'b1;
    end else if (cpu_done) begin
      cpu_wait_q <= 1'b0;
    end
  end

  always_comb begin
    if (!f_past_valid) begin
      assume (!rst_n);
    end else begin
      assume (rst_n);
    end
    // CPU never asserts cpu_req and ipl_start in the same cycle, and waits for
    // cpu_done before issuing another cpu_req.
    assume (!(cpu_req && ipl_start));
    if (cpu_wait_q && !cpu_done) begin
      assume (!cpu_req);
    end
    // IPL only starts when channel is idle.
    if (busy || cpu_wait_q) begin
      assume (!ipl_start);
    end
  end

  // Structural safety invariants that hold every cycle after reset.
  always_comb begin
    // Channel never writes storage without ch_mem_req or when protection fails.
    assert (!ch_mem_we || (ch_mem_req && !ch_mem_prot_err));
    // Channel never accesses storage out of range.
    if (ch_mem_req && ch_mem_we) begin
      assert (ch_mem_addr < MEM_SIZE);
    end
    // Channel never drives io_wr_valid when protection fails.
    assert (!io_wr_valid || !ch_mem_prot_err);
  end

  logic ch_present;
  assign ch_present = (cpu_io_addr[10:8] < 3'd7) && io_chan_present[cpu_io_addr[10:8]];

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(!rst_n)) begin
      assert (!busy);
      assert (!cpu_done);
      assert (!ipl_done);
      assert (!io_int_pending);
    end

    if (f_past_valid && rst_n && $past(rst_n)) begin
      // TCH on channel 7 is always not operational (CC 3).
      if ($past(cpu_req) && $past(cpu_op) == 2'd3 && $past(cpu_io_addr[10:8]) == 3'd7) begin
        assert (cpu_done && cpu_cc == 2'd3 && !cpu_store_csw);
      end

      // SIO on absent device when idle -> CC 3, no CSW stored.
      if ($past(cpu_req) && $past(cpu_op) == 2'd0 && !$past(busy) &&
          !$past(io_dev_present) && !$past(ch_mem_req)) begin
        assert (cpu_done && cpu_cc == 2'd3 && !cpu_store_csw);
      end

      // SIO with unaligned CAW or nonzero CAW[27:24] -> CC 1 + CS_PROG (when channel & device present).
      if ($past(cpu_req) && $past(cpu_op) == 2'd0 && !$past(busy) &&
          $past(ch_present) &&
          $past(io_dev_present) && !$past(io_int_pending) && !$past(ch_mem_req) &&
          ($past(cpu_caw[27:24]) != 4'd0 || $past(cpu_caw[2:0]) != 3'd0 ||
           $past(cpu_caw[23:0]) >= MEM_SIZE)) begin
        assert (cpu_done && cpu_cc == 2'd1 && cpu_store_csw &&
                ((cpu_csw[23:16] & CS_PROG) != 8'd0));
      end

      // Bounded-response: any CPU I/O request while channel is busy responds in 1 cycle (#18, #44).
      if ($past(cpu_req) && $past(busy)) begin
        assert (cpu_done);
      end

      // SIO while channel is busy -> CC 2 (or CC 3 if channel absent), never hangs (#18).
      if ($past(cpu_req) && ($past(cpu_op) == 2'd0) && $past(busy)) begin
        assert (cpu_done && ((cpu_cc == 2'd2) || (cpu_cc == 2'd3)) && !cpu_store_csw);
      end

      // SIO while an interruption is pending -> CC 2 (or CC 3), pending slot preserved (#21).
      if ($past(cpu_req) && ($past(cpu_op) == 2'd0) && !$past(busy) &&
          $past(io_int_pending) && !$past(io_int_ack) && !$past(ch_mem_req)) begin
        assert (cpu_done && ((cpu_cc == 2'd2) || (cpu_cc == 2'd3)) && io_int_pending);
      end

      // HIO on busy addressed device -> CC 2, halts, clears busy, queues pending int (#23).
      if ($past(cpu_req) && ($past(cpu_op) == 2'd2) && $past(busy) &&
          ($past(cpu_io_addr) == $past(io_dev_addr)) &&
          $past(ch_present)) begin
        assert (cpu_done && (cpu_cc == 2'd2) && !cpu_store_csw &&
                io_halt_req && !busy && io_int_pending);
      end

      // IPL on absent/not-ready device -> immediate error pulse.
      if ($past(ipl_start) && !$past(busy) && !$past(ch_mem_req) &&
          (!$past(io_dev_present) || !$past(io_dev_ready))) begin
        assert (ipl_done && ipl_err && !busy);
      end

      // Non-vacuity cover points.
      cover (cpu_done && cpu_cc == 2'd0 && busy);
      cover (cpu_done && cpu_cc == 2'd1 && cpu_store_csw && ((cpu_csw[23:16] & CS_PROG) != 8'd0));
      cover (cpu_done && cpu_cc == 2'd2 && io_halt_req);
      cover (io_int_pending);
      cover (ch_mem_we);
      cover (ipl_done && !ipl_err);
    end
  end

endmodule
