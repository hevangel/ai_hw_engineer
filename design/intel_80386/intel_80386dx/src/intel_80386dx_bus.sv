// Intel 386 DX bus unit: converts core transactions into 32-bit bus cycles
// (Intel386 DX datasheet 231630, section 5.4 "Bus functional
// description").
//
// One clk of this module is one bus state (T1, T2) of the 386 DX, i.e. two
// CLK2 periods; the CLK2 phase is not modelled. Each core transaction (1-4
// bytes at any byte address) becomes one or two aligned doubleword cycles
// with BE3#-BE0# selecting the byte lanes; data sits on the lanes of its
// address. A cycle is T1 (ADS# low, address and status valid) followed by
// T2 states until READY# is sampled low. BS16# sampled low with READY#
// ends a cycle that still has upper-half bytes enabled after the lower
// half, and a further cycle with only BE3#/BE2# runs for the upper half
// (datasheet 5.4.3, "Dynamic data bus sizing").
//
// Address pipelining (datasheet 5.4.2): NA# low in a T2 of a cycle whose
// successor is already known (the second doubleword of a misaligned
// transfer, or the second INTA cycle) issues the successor's address,
// byte enables and ADS# during that T2. When READY# ends the current cycle
// the successor continues directly in T2 (its T1 was overlapped).
//
// Cycle definition (M/IO#, D/C#, W/R#): 000 interrupt acknowledge,
// 010 I/O read, 011 I/O write, 100 code read, 101 halt (address 2),
// 110 memory read, 111 memory write. An interrupt acknowledge runs two
// locked INTA cycles (A2 = 1, then A2 = 0); the vector is read from D7-D0
// in the second.
//
// Across transactions, the lookahead port (nx_*: an aligned code
// doubleword read offered by the prefetch queue) is issued the same way when
// the current cycle is the last of its transaction: READY# then completes
// the transaction (ack_o) and the lookahead read continues in its T2.
//
// HOLD is granted between transactions and between the two cycles of an
// unlocked misaligned transfer, but not before the second cycle that BS16#
// needs (hardware manual 231732-005, section 3.6). A second cycle that NA#
// has already put on the pins runs first. The 386 SX never splits a transfer
// (datasheet, "HOLD latency"), so intel_80386sx_bus has no such state.
//
// ASSUMPTION: B1. Only the prefetch queue's next code read is known ahead:
// core data transactions are presented after the previous one completes and
// start with a T1. A cycle that has bytes in both halves is not pipelined,
// because BS16# (sampled with READY#) may still require an upper-half cycle
// before its successor.
// ASSUMPTION: B2. The idle states between the two INTA cycles and the
// prefetch-driven bus ordering of the original part are not modelled.
module intel_80386dx_bus (
    input  logic        clk,
    input  logic        rst_n,
    // Core transaction port
    input  logic        req_i,
    input  logic        we_i,
    input  logic        io_i,
    input  logic        fetch_i,
    input  logic        inta_i,
    input  logic        special_i,
    input  logic        lock_i,
    input  logic [31:0] addr_i,
    input  logic [2:0]  size_i,
    input  logic [31:0] wdata_i,
    input  logic        nx_valid_i,
    input  logic [31:2] nx_addr_i,
    output logic        nx_take_o,
    output logic        ack_o,
    output logic [31:0] rdata_o,
    // 386 DX pins (active-low signals end in _n)
    output logic        ads_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        lock_n,
    output logic [31:0] d_o,
    output logic        d_oe,
    input  logic [31:0] d_i,
    input  logic        ready_n,
    input  logic        na_n,
    input  logic        bs16_n,
    input  logic        hold,
    output logic        hlda
);
  typedef enum logic [2:0] {B_IDLE, B_T1, B_T2, B_DONE, B_SPLIT} bstate_t;
  bstate_t st;
  logic [3:0] mask0, mask1, cur_mask;
  logic [29:0] dw0;
  logic second, two, inta2, is_inta, piped, xpiped, cur_doe;
  logic [2:0] size_q;
  logic [63:0] lanes;     // byte lanes of both doublewords
  logic [63:0] wlanes;
  logic [31:0] wbuf;       // write lanes of the second doubleword
  logic [1:0] a_lo_q;     // byte offset of the request in its first doubleword

  // Byte-lane masks of the request.
  logic [6:0] first_end;
  always_comb begin
    first_end = {5'b0, addr_i[1:0]} + {4'b0, size_i};
    mask0 = 4'b0;
    mask1 = 4'b0;
    for (int k = 0; k < 4; k++) begin
      if (k >= addr_i[1:0] && 7'(k) < first_end) mask0[k] = 1'b1;
      if (7'(k + 4) < first_end) mask1[k] = 1'b1;
    end
    wlanes = {32'b0, wdata_i} << (8 * addr_i[1:0]);
  end

  // The successor of the current cycle within the transaction, if known.
  logic has_next, both_halves;
  always_comb begin
    has_next = is_inta ? !inta2 : (two && !second);
    both_halves = cur_mask[1:0] != 2'b0 && cur_mask[3:2] != 2'b0;
  end

  assign hlda = hold && (st == B_IDLE || st == B_SPLIT) && lock_n;
  // The data bus follows the current cycle, not the (possibly pipelined)
  // address and status pins.
  assign d_oe = (st == B_T1 || st == B_T2) && cur_doe;

  // This cycle's read lanes merged into the transaction image.
  // HRM 3.1.9 (BS16 cycle): when BS16# is active and only BE2#/BE3# are
  // active, data for D31-D24 arrives on D15-D8 and D23-D16 on D7-D0.
  logic [63:0] lanes_n;
  logic [31:0] din_m;
  always_comb begin
    din_m = (!bs16_n && cur_mask[1:0] == 2'b00) ? {d_i[15:0], d_i[15:0]} : d_i;
    lanes_n = lanes;
    for (int k = 0; k < 4; k++)
      if (cur_mask[k]) lanes_n[(second ? 32 : 0) + 8 * k +: 8] = din_m[8 * k +: 8];
  end

  always_ff @(posedge clk) begin
    ack_o <= 1'b0;
    nx_take_o <= 1'b0;
    if (!rst_n) begin
      xpiped <= 1'b0; cur_doe <= 1'b0; size_q <= 3'd0;
      st <= B_IDLE;
      ads_n <= 1'b1; a_o <= '0; be_n <= 4'hF; mio_o <= 1'b1; dc_o <= 1'b1; wr_o <= 1'b0;
      lock_n <= 1'b1; d_o <= '0; rdata_o <= '0; lanes <= '0; wbuf <= '0;
      second <= 1'b0; two <= 1'b0; inta2 <= 1'b0; is_inta <= 1'b0; piped <= 1'b0;
      dw0 <= '0; cur_mask <= 4'b0; a_lo_q <= 2'd0;
    end else begin
      case (st)
        B_IDLE: begin
          if (req_i && !ack_o && (!hold || !lock_n)) begin
            dw0 <= addr_i[31:2];
            two <= mask1 != 4'b0 && !inta_i && !special_i;
            second <= 1'b0;
            inta2 <= 1'b0;
            is_inta <= inta_i;
            piped <= 1'b0;
            lanes <= '0;
            wbuf <= wlanes[63:32];
            a_lo_q <= (inta_i || special_i) ? 2'd0 : addr_i[1:0];
            size_q <= size_i;
            xpiped <= 1'b0;
            cur_doe <= we_i && !special_i;
            st <= B_T1;
            ads_n <= 1'b0;
            lock_n <= !(inta_i || lock_i);
            if (inta_i) begin
              a_o <= 30'd1; be_n <= 4'b1110; mio_o <= 1'b0; dc_o <= 1'b0; wr_o <= 1'b0;
              cur_mask <= 4'b0001;
            end else if (special_i) begin
              // Halt (byte address 2, BE2#) or shutdown (byte address 0,
              // BE0#) special cycle.
              a_o <= 30'd0; mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b1;
              be_n <= addr_i[1] ? 4'b1011 : 4'b1110;
              cur_mask <= addr_i[1] ? 4'b0100 : 4'b0001;
            end else begin
              a_o <= addr_i[31:2]; be_n <= ~mask0; cur_mask <= mask0;
              mio_o <= !io_i; dc_o <= !fetch_i; wr_o <= we_i;
              d_o <= wdup(wlanes[31:0], mask0);
            end
          end else if (!lock_i) begin
            lock_n <= 1'b1;
          end
        end
        B_T1: begin
          ads_n <= 1'b1;
          st <= B_T2;
        end
        B_T2: begin
          ads_n <= 1'b1;
          if (!ready_n) begin
            // Capture the enabled lanes of this cycle.
            lanes <= lanes_n;
            if (!bs16_n && both_halves) begin
              // 16-bit cycle: run the upper half separately.
              cur_mask <= {cur_mask[3:2], 2'b00};
              be_n <= ~{cur_mask[3:2], 2'b00};
              d_o <= wdup(d_o, {cur_mask[3:2], 2'b00});
              ads_n <= 1'b0;
              st <= B_T1;
            end else if (piped) begin
              // The successor's address is already out: continue in its T2.
              piped <= 1'b0;
              if (is_inta) inta2 <= 1'b1;
              else begin second <= 1'b1; cur_mask <= ~be_n; d_o <= wdup(wbuf, ~be_n); end
            end else if (has_next) begin
              if (is_inta) begin inta2 <= 1'b1; a_o <= 30'd0; end
              else begin
                second <= 1'b1;
                a_o <= dw0 + 30'd1;
                cur_mask <= ~be_n_next(); be_n <= be_n_next();
                d_o <= wdup(wbuf, ~be_n_next());
              end
              if (hold && !is_inta && lock_n) st <= B_SPLIT;
              else begin
                ads_n <= 1'b0;
                st <= B_T1;
              end
            end else if (xpiped) begin
              // End of the transaction; the lookahead read is already
              // addressed and continues in its T2.
              rdata_o <= 32'(lanes_n >> (8 * a_lo_q));
              ack_o <= 1'b1;
              if (!lock_i) lock_n <= 1'b1;
              xpiped <= 1'b0;
              two <= 1'b0; second <= 1'b0; inta2 <= 1'b0; is_inta <= 1'b0; piped <= 1'b0;
              lanes <= '0; a_lo_q <= 2'd0; size_q <= 3'd4; cur_mask <= 4'hF; cur_doe <= 1'b0;
            end else st <= B_DONE;
          end else if (!na_n && !has_next && !xpiped && !both_halves && !is_inta && lock_n && nx_valid_i) begin
            // NA# at the last cycle of a transaction: issue the lookahead
            // code read.
            xpiped <= 1'b1;
            nx_take_o <= 1'b1;
            ads_n <= 1'b0;
            dw0 <= nx_addr_i;
            a_o <= nx_addr_i; be_n <= 4'h0; mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b0;
          end else if (!na_n && has_next && !piped && !both_halves) begin
            // NA#: issue the successor's address during this T2.
            piped <= 1'b1;
            ads_n <= 1'b0;
            if (is_inta) a_o <= 30'd0;
            else begin a_o <= dw0 + 30'd1; be_n <= be_n_next(); end
          end
        end
        B_SPLIT: if (!hold) begin  // HLDA; the second cycle is on the other pins
          ads_n <= 1'b0;
          st <= B_T1;
        end
        default: begin
          if (!lock_i) lock_n <= 1'b1;
          be_n <= 4'hF;
          rdata_o <= 32'(lanes >> (8 * a_lo_q));
          ack_o <= 1'b1;
          st <= B_IDLE;
        end
      endcase
    end
  end

  // Write data duplication (datasheet 231630, 5.4 "Data bus transfers and
  // operand alignment"): a cycle with only BE2#/BE3# active also drives
  // D31-D16 on D15-D0, whether or not BS16# follows. This lets a 16-bit
  // device on D15-D0 take the upper half.
  function automatic logic [31:0] wdup(input logic [31:0] d, input logic [3:0] m);
    wdup = (m[1:0] == 2'b00) ? {d[31:16], d[31:16]} : d;
    if (m[3:2] == 2'b00) wdup = d;   // no upper lanes: nothing to duplicate
  endfunction

  // Byte enables of the second doubleword: the bytes beyond the first.
  function automatic logic [3:0] be_n_next();
    logic [3:0] m;
    logic [3:0] rest;
    rest = {1'b0, size_q} + {2'b0, a_lo_q} - 4'd4;   // bytes in the second doubleword
    m = 4'b0;
    for (int k = 0; k < 4; k++) if (4'(k) < rest) m[k] = 1'b1;
    be_n_next = ~m;
  endfunction
endmodule
