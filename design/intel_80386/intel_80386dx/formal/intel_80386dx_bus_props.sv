// Formal harness: intel_80386dx_bus against a pin-level memory.
//
// The environment is a memory on the DX pins with arbitrary wait states,
// BS16# and NA# in every T2, and HOLD. A 16-bit device (BS16#) takes upper-
// half write data from D15-D0, so write data duplication is part of the
// check. One byte at an arbitrary address W is tracked: memW is the byte the
// pins left in memory; shadow is the byte the core transactions imply.
//
//  A1 data: a read transaction that covers W returns shadow in that byte;
//     with no transaction in flight memW = shadow;
//  A2 protocol: ADS# is never low in two consecutive clocks; READY# is only
//     honoured in a T2; D31-D0 is driven only in write cycles; HLDA only
//     with no cycle on the pins, and never before the second cycle that
//     BS16# needs;
//  A3 liveness: with READY# within 3 wait states, every request is
//     acknowledged within 40 clocks, not counting those with HLDA.
// The lookahead port (nx_valid_i) is held off here; a separate harness
// covers the prefetch queue.
module intel_80386dx_bus_props (
    input logic        clk,
    input logic        req_i,
    input logic        we_i,
    input logic        io_i,
    input logic        inta_i,
    input logic        special_i,
    input logic [31:0] addr_i,
    input logic [2:0]  size_i,
    input logic [31:0] wdata_i,
    input logic [31:0] d_i,
    input logic        ready_n,
    input logic        na_n,
    input logic        bs16_n,
    input logic        hold
);
  logic rst_n;
  logic init = 1'b1;
  always_ff @(posedge clk) init <= 1'b0;
  assign rst_n = !init;

  logic        ack_o, nx_take_o;
  logic [31:0] rdata_o, d_o;
  logic        ads_n, mio_o, dc_o, wr_o, lock_n, d_oe, hlda;
  logic [31:2] a_o;
  logic [3:0]  be_n;

  intel_80386dx_bus dut (
      .clk(clk), .rst_n(rst_n),
      .req_i(req_i), .we_i(we_i), .io_i(io_i), .fetch_i(1'b0), .inta_i(inta_i),
      .special_i(special_i), .lock_i(1'b0), .addr_i(addr_i), .size_i(size_i), .wdata_i(wdata_i),
      .nx_valid_i(1'b0), .nx_addr_i(30'b0), .nx_take_o(nx_take_o),
      .ack_o(ack_o), .rdata_o(rdata_o),
      .ads_n(ads_n), .a_o(a_o), .be_n(be_n), .mio_o(mio_o), .dc_o(dc_o),
      .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe), .d_i(d_i),
      .ready_n(ready_n), .na_n(na_n), .bs16_n(bs16_n), .hold(hold), .hlda(hlda));

  (* anyconst *) logic [31:0] W;
  (* anyconst *) logic [7:0]  mem_init;

  // ---- core-side discipline: a request holds its fields until ack_o.
  logic busy;            // a transaction is in flight
  logic [31:0] t_addr, t_wdata;
  logic [2:0]  t_size;
  logic        t_we, t_io, t_inta, t_special;
  always_ff @(posedge clk) begin
    if (init) busy <= 1'b0;
    else if (ack_o) busy <= 1'b0;
    else if (req_i) begin
      busy <= 1'b1;
      t_addr <= addr_i; t_wdata <= wdata_i; t_size <= size_i;
      t_we <= we_i; t_io <= io_i; t_inta <= inta_i; t_special <= special_i;
    end
  end
  always_comb begin
    assume (size_i >= 3'd1 && size_i <= 3'd4);
    assume (!(inta_i && special_i));
    if (inta_i || special_i) assume (!we_i && !io_i && size_i == 3'd1);
    if (busy) begin
      assume (req_i && addr_i == t_addr && wdata_i == t_wdata && size_i == t_size &&
              we_i == t_we && io_i == t_io && inta_i == t_inta && special_i == t_special);
    end
  end
  // after ack_o, the core takes a clock before the next request
  always_ff @(posedge clk) if (!init && $past(ack_o)) assume (!req_i);

  // ---- pin-cycle tracking: cur (address out, in T1 or T2), nxt (pipelined)
  logic        cur_v, cur_t2, nxt_v;
  logic [31:2] cur_a, nxt_a;
  logic [3:0]  cur_be, nxt_be;
  logic        cur_wr, cur_mem, nxt_wr, nxt_mem;
  logic [1:0]  waits;
  wire  pin_mem = mio_o && !(wr_o && !dc_o);     // memory read or write
  wire  ending  = cur_v && cur_t2 && !ready_n;
  // lanes moved by the ending cycle (BS16# splits a both-halves cycle)
  wire [3:0] cur_l  = ~cur_be;
  wire [3:0] lanes  = (!bs16_n && cur_l[1:0] != 0 && cur_l[3:2] != 0) ? {2'b00, cur_l[1:0]} : cur_l;
  wire       hitW   = cur_mem && cur_a == W[31:2] && lanes[W[1:0]];
  wire [7:0] d_lane = (!bs16_n && W[1]) ? d_i[8 * W[0] +: 8] : d_i[8 * W[1:0] +: 8];
  wire [7:0] o_lane = (!bs16_n && W[1]) ? d_o[8 * W[0] +: 8] : d_o[8 * W[1:0] +: 8];

  logic [7:0] memW, shadow;
  always_ff @(posedge clk) begin
    if (init) begin
      cur_v <= 1'b0; nxt_v <= 1'b0; cur_t2 <= 1'b0; waits <= 2'd0;
      memW <= mem_init; shadow <= mem_init;
    end else begin
      if (ending && hitW && cur_wr) memW <= o_lane;
      // cycle bookkeeping
      if (!ads_n && cur_v && cur_t2 && !ending) begin
        nxt_v <= 1'b1; nxt_a <= a_o; nxt_be <= be_n; nxt_wr <= wr_o; nxt_mem <= pin_mem;
      end else if (!ads_n && ending) begin
        cur_v <= 1'b1; cur_t2 <= 1'b1; cur_a <= a_o; cur_be <= be_n; cur_wr <= wr_o; cur_mem <= pin_mem;
      end else if (!ads_n) begin
        cur_v <= 1'b1; cur_t2 <= 1'b0; cur_a <= a_o; cur_be <= be_n; cur_wr <= wr_o; cur_mem <= pin_mem;
      end else if (ending && nxt_v) begin
        nxt_v <= 1'b0;
        cur_t2 <= 1'b1; cur_a <= nxt_a; cur_be <= nxt_be; cur_wr <= nxt_wr; cur_mem <= nxt_mem;
      end else if (ending) cur_v <= 1'b0;
      else if (cur_v) cur_t2 <= 1'b1;
      waits <= (cur_v && cur_t2 && ready_n) ? waits + 2'd1 : 2'd0;
      // the core's view of the byte
      if (ack_o && busy && t_we && !t_io && !t_special && (W - t_addr) < {29'b0, t_size})
        shadow <= t_wdata[8 * (W - t_addr) +: 8];
    end
  end

  // ---- environment
  always_comb begin
    if (!(cur_v && cur_t2)) assume (ready_n);
    if (cur_v && cur_t2 && !cur_wr && hitW) assume (d_lane == memW);
    if (waits == 2'd3) assume (!ready_n);
  end

  // ---- A1 data
  always_ff @(posedge clk) if (!init) begin
    if (ack_o && busy && !t_we && !t_io && !t_inta && !t_special && (W - t_addr) < {29'b0, t_size})
      assert (rdata_o[8 * (W - t_addr) +: 8] == shadow);
    if (!busy && !cur_v && !nxt_v) assert (memW == shadow);
  end

  logic half;            // BS16# ended a cycle that also needs the upper half
  logic split;           // a misaligned transfer has run its first cycle only
  always_ff @(posedge clk) begin
    if (init) begin half <= 1'b0; split <= 1'b0; end
    else begin
      if (ending) half <= !bs16_n && cur_l[1:0] != 2'b0 && cur_l[3:2] != 2'b0;
      else if (!ads_n) half <= 1'b0;
      if (!busy || ack_o) split <= 1'b0;
      else if (ending && cur_mem && cur_a == t_addr[31:2] && {1'b0, t_addr[1:0]} + t_size > 3'd4) split <= 1'b1;
    end
    if (!init) cover (hlda && split && !t_we);
    if (!init) cover (ack_o && t_we && $past(split) && $past(hlda, 6));
  end

  // ---- A2 protocol
  always_ff @(posedge clk) if (!init) begin
    if (!$past(init)) assert (!(!ads_n && !$past(ads_n)));
    if (d_oe) assert (cur_v && cur_wr || !ads_n && wr_o);
    if (hlda) assert (!cur_v && !nxt_v && !half);
    if (!ads_n) assert (be_n != 4'hF);
  end

  // ---- A3 liveness (bounded)
  logic [5:0] age;
  always_ff @(posedge clk) begin
    if (init || !busy || ack_o) age <= 6'd0;
    else if (!hlda) age <= age + 6'd1;
  end
  always_ff @(posedge clk) if (!init) assert (age < 6'd40);
endmodule
