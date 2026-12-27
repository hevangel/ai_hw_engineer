// Intel 386 code prefetch queue (shared by the 386 DX and 386 SX chip tops).
//
// Sits between the execution core's transaction port and the bus unit. The
// core fetches instruction bytes one at a time by physical address
// (ASSUMPTION A1); the queue answers them from a 16-byte window of aligned
// code doublewords that it reads ahead of the core. Because the next
// prefetch address is known in advance, it is offered to the bus unit on a
// lookahead port (nx_*), which the bus unit issues as a pipelined address
// (NA#) during the T2 of the cycle in progress, across transaction
// boundaries (datasheet 231630 section 5.4.2).
//
// Rules (ASSUMPTION Q1-Q4 in spec/spec.md):
//  Q1. The window holds up to four doublewords [q_base, f_next). Prefetching
//      stops at a 4 KB page boundary: a physical address beyond it is only
//      used once the core has fetched from it (the linear-to-physical
//      mapping of the next page is not known before).
//  Q2. A fetch inside [q_base, f_next] advances q_base to its doubleword
//      (earlier bytes are consumed). Any other fetch flushes the queue and
//      restarts it at the fetch address; in-flight prefetches are discarded
//      as they complete.
//  Q3. A core memory write that overlaps the window, any I/O write and
//      flush_i (the bench's external memory updates) flush the queue, so
//      self-modifying code behaves as on an instruction-coherent machine.
//  Q4. Core data transactions have priority: while one is waiting, no new
//      prefetch is offered; it starts on the request port once the bus has
//      no cycle in progress.
module intel_80386_pfq (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush_i,
    // Core side
    input  logic        c_req_i,
    input  logic        c_we_i,
    input  logic        c_io_i,
    input  logic        c_fetch_i,
    input  logic        c_inta_i,
    input  logic        c_special_i,
    input  logic        c_lock_i,
    input  logic [31:0] c_addr_i,
    input  logic [2:0]  c_size_i,
    input  logic [31:0] c_wdata_i,
    output logic        c_ack_o,
    output logic [31:0] c_rdata_o,
    // Bus-unit side
    output logic        b_req_o,
    output logic        b_we_o,
    output logic        b_io_o,
    output logic        b_fetch_o,
    output logic        b_inta_o,
    output logic        b_special_o,
    output logic        b_lock_o,
    output logic [31:0] b_addr_o,
    output logic [2:0]  b_size_o,
    output logic [31:0] b_wdata_o,
    input  logic        b_ack_i,
    input  logic [31:0] b_rdata_i,
    output logic        nx_valid_o,
    output logic [31:2] nx_addr_o,
    input  logic        nx_take_i
);
  logic [31:0] q_data [4];
  logic [29:0] q_base, l_next, f_next;  // doubleword addresses
  logic sv;                             // stream valid
  logic [1:0] infl;                     // bus transactions in flight (0-2)
  logic t0, t1;                         // tags of in-flight entries: 1 = core
  logic [1:0] drop;                     // in-flight prefetches to discard
  logic core_issued;

  logic [29:0] a_dw;
  logic in_win, hit, core_data, fetch_wait, pf_ok, nx_ok;
  always_comb begin
    a_dw = c_addr_i[31:2];
    in_win = sv && a_dw >= q_base && a_dw <= f_next;
    hit = in_win && a_dw < l_next;
    core_data = c_req_i && !c_ack_o && !c_fetch_i && !core_issued;
    fetch_wait = c_req_i && !c_ack_o && c_fetch_i;
    pf_ok = sv && !c_lock_i && (f_next - q_base) < 30'd4 && f_next[29:10] == q_base[29:10];
    nx_ok = pf_ok && !core_data && infl == 2'd1 && !flush_i && !(fetch_wait && !in_win);
  end
  // No prefetch starts inside a locked sequence. One requested just before it
  // runs first, with LOCK# high (231732-005 sec. 3.5.1).
  assign b_lock_o = c_lock_i && !b_fetch_o;
  assign nx_valid_o = nx_ok;
  assign nx_addr_o = f_next;

  // Write snoop: does [addr, addr+size) touch the window?
  logic [29:0] w_last;
  logic w_hits;
  always_comb begin
    w_last = 30'((c_addr_i + {29'b0, c_size_i} - 32'd1) >> 2);
    w_hits = sv && !(w_last < q_base || a_dw > f_next);
  end

  always_ff @(posedge clk) begin
    c_ack_o <= 1'b0;
    if (!rst_n) begin
      sv <= 1'b0; infl <= 2'd0; t0 <= 1'b0; t1 <= 1'b0; drop <= 2'd0;
      q_base <= '0; l_next <= '0; f_next <= '0; core_issued <= 1'b0;
      b_req_o <= 1'b0; b_we_o <= 1'b0; b_io_o <= 1'b0; b_fetch_o <= 1'b0; b_inta_o <= 1'b0;
      b_special_o <= 1'b0; b_addr_o <= '0; b_size_o <= 3'd0; b_wdata_o <= '0; c_rdata_o <= '0;
      for (int k = 0; k < 4; k++) q_data[k] <= '0;
    end else begin
      logic [1:0] n_infl, n_drop;
      logic n_t0, n_t1, n_sv;
      logic [29:0] n_f_next, n_l_next, n_q_base;
      n_infl = infl; n_t0 = t0; n_t1 = t1; n_f_next = f_next; n_drop = drop;
      n_sv = sv; n_l_next = l_next; n_q_base = q_base;
      // Completions arrive in issue order.
      if (b_ack_i) begin
        b_req_o <= 1'b0;
        if (t0) begin
          c_ack_o <= 1'b1;
          c_rdata_o <= b_rdata_i;
          core_issued <= 1'b0;
        end else if (drop != 2'd0) n_drop = drop - 2'd1;
        else begin
          q_data[l_next[1:0]] <= b_rdata_i;
          n_l_next = l_next + 30'd1;
        end
        n_infl = infl - 2'd1; n_t0 = t1;
      end
      if (nx_take_i) begin
        if (n_infl == 2'd0) n_t0 = 1'b0; else n_t1 = 1'b0;
        n_infl = n_infl + 2'd1;
        n_f_next = f_next + 30'd1;
      end
      if (flush_i) begin
        // Every prefetch in flight is stale.
        n_sv = 1'b0;
        n_drop = n_infl - {1'b0, n_infl != 2'd0 && n_t0};
      end else if (fetch_wait) begin
        if (in_win) begin
          n_q_base = a_dw;
          if (hit) begin
            c_ack_o <= 1'b1;
            c_rdata_o <= 32'(q_data[a_dw[1:0]] >> (8 * c_addr_i[1:0]));
          end
        end else begin
          // Q2: restart the stream at the fetch address.
          n_sv = 1'b1;
          n_q_base = a_dw; n_l_next = a_dw; n_f_next = a_dw;
          n_drop = n_infl - {1'b0, n_infl != 2'd0 && n_t0};
        end
      end
      // Issue on the request port when the bus has nothing in flight.
      if (n_infl == 2'd0 && !b_req_o) begin
        if (core_data) begin
          b_req_o <= 1'b1; core_issued <= 1'b1;
          b_we_o <= c_we_i; b_io_o <= c_io_i; b_fetch_o <= 1'b0; b_inta_o <= c_inta_i;
          b_special_o <= c_special_i; b_addr_o <= c_addr_i; b_size_o <= c_size_i; b_wdata_o <= c_wdata_i;
          n_t0 = 1'b1; n_infl = 2'd1;
          // Q3: writes into the window and I/O writes flush the queue.
          if (c_we_i && !c_special_i && (c_io_i || w_hits)) n_sv = 1'b0;
        end else if (n_sv && (n_f_next - n_q_base) < 30'd4 && n_f_next[29:10] == n_q_base[29:10]
                     && !c_lock_i && !(c_req_i && !c_ack_o && !c_fetch_i)) begin
          b_req_o <= 1'b1;
          b_we_o <= 1'b0; b_io_o <= 1'b0; b_fetch_o <= 1'b1; b_inta_o <= 1'b0; b_special_o <= 1'b0;
          b_addr_o <= {n_f_next, 2'b00}; b_size_o <= 3'd4; b_wdata_o <= '0;
          n_t0 = 1'b0; n_infl = 2'd1;
          n_f_next = n_f_next + 30'd1;
        end
      end
      infl <= n_infl; t0 <= n_t0; t1 <= n_t1; drop <= n_drop; sv <= n_sv;
      f_next <= n_f_next; l_next <= n_l_next; q_base <= n_q_base;
    end
  end

endmodule
