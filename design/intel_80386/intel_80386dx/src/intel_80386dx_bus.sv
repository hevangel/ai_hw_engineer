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
// Cycle definition (M/IO#, D/C#, W/R#): 000 interrupt acknowledge,
// 010 I/O read, 011 I/O write, 100 code read, 101 halt (address 2),
// 110 memory read, 111 memory write. An interrupt acknowledge runs two
// locked INTA cycles (A2 = 1, then A2 = 0); the vector is read from D7-D0
// in the second.
//
// ASSUMPTION: B1. NA# (address pipelining) is ignored: every cycle is
// non-pipelined, which the 386 DX also produces when NA# is not asserted.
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
    input  logic [31:0] addr_i,
    input  logic [2:0]  size_i,
    input  logic [31:0] wdata_i,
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
  typedef enum logic [1:0] {B_IDLE, B_T1, B_T2, B_DONE} bstate_t;
  bstate_t st;
  logic [3:0] mask0, mask1, cur_mask;
  logic [29:0] dw0;
  logic second, two, inta2;
  logic [63:0] lanes;     // byte lanes of both doublewords
  logic [63:0] wlanes;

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

  /* verilator lint_off UNUSEDSIGNAL */
  logic unused_na = na_n;
  /* verilator lint_on UNUSEDSIGNAL */

  assign hlda = hold && st == B_IDLE;
  assign d_oe = (st == B_T1 || st == B_T2) && wr_o && !(mio_o && !dc_o);

  always_ff @(posedge clk) begin
    ack_o <= 1'b0;
    if (!rst_n) begin
      st <= B_IDLE;
      ads_n <= 1'b1; a_o <= '0; be_n <= 4'hF; mio_o <= 1'b1; dc_o <= 1'b1; wr_o <= 1'b0;
      lock_n <= 1'b1; d_o <= '0; rdata_o <= '0; lanes <= '0;
      second <= 1'b0; two <= 1'b0; inta2 <= 1'b0;
      dw0 <= '0; cur_mask <= 4'b0;
    end else begin
      case (st)
        B_IDLE: begin
          if (req_i && !ack_o && !hold) begin
            dw0 <= addr_i[31:2];
            two <= mask1 != 4'b0 && !inta_i && !special_i;
            second <= 1'b0;
            inta2 <= 1'b0;
            lanes <= '0;
            st <= B_T1;
            ads_n <= 1'b0;
            if (inta_i) begin
              a_o <= 30'd1; be_n <= 4'b1110; mio_o <= 1'b0; dc_o <= 1'b0; wr_o <= 1'b0;
              lock_n <= 1'b0; cur_mask <= 4'b0001;
            end else if (special_i) begin
              a_o <= 30'd0; be_n <= 4'b1011; mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b1;
              cur_mask <= 4'b0100;
            end else begin
              a_o <= addr_i[31:2]; be_n <= ~mask0; cur_mask <= mask0;
              mio_o <= !io_i; dc_o <= !fetch_i; wr_o <= we_i;
              d_o <= wlanes[31:0];
            end
          end
        end
        B_T1: begin
          ads_n <= 1'b1;
          st <= B_T2;
        end
        B_T2: begin
          if (!ready_n) begin
            // Capture the enabled lanes of this cycle.
            for (int k = 0; k < 4; k++)
              if (cur_mask[k]) lanes[(second ? 32 : 0) + 8 * k +: 8] <= d_i[8 * k +: 8];
            if (!bs16_n && cur_mask[1:0] != 2'b0 && cur_mask[3:2] != 2'b0) begin
              // 16-bit cycle: run the upper half separately.
              cur_mask <= {cur_mask[3:2], 2'b00};
              be_n <= ~{cur_mask[3:2], 2'b00};
              ads_n <= 1'b0;
              st <= B_T1;
            end else if (inta_i && !inta2) begin
              inta2 <= 1'b1;
              a_o <= 30'd0;
              ads_n <= 1'b0;
              st <= B_T1;
            end else if (two && !second) begin
              second <= 1'b1;
              a_o <= dw0 + 30'd1;
              cur_mask <= mask1; be_n <= ~mask1;
              d_o <= wlanes[63:32];
              ads_n <= 1'b0;
              st <= B_T1;
            end else st <= B_DONE;
          end
        end
        default: begin
          lock_n <= 1'b1;
          be_n <= 4'hF;
          rdata_o <= 32'(lanes >> (8 * a_lo_q));
          ack_o <= 1'b1;
          st <= B_IDLE;
        end
      endcase
    end
  end

  // Byte offset of the request within its first doubleword.
  logic [1:0] a_lo_q;
  always_ff @(posedge clk) if (st == B_IDLE && req_i) a_lo_q <= (inta_i || special_i) ? 2'd0 : addr_i[1:0];
endmodule
