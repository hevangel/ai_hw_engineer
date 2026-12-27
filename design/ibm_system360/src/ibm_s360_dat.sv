// IBM System/360 Model 67 — 24-bit Dynamic Address Translation (DAT) Unit
// with 8-Entry Associative Array (TLB).
//
// Reference:
//   - IBM System/360 Model 67 Functional Characteristics (GA27-2719-0, pp. 13-22)
//   - Virtual address (24-bit mode):
//       va[23:20] = 4-bit Segment Index (16 segments x 1 MiB)
//       va[19:12] = 8-bit Page Index    (256 pages x 4 KiB per segment)
//       va[11:0]  = 12-bit Byte Offset  (within 4 KiB page)
//   - Segment Table Register (Control Register 0 / Table Register):
//       seg_tbl_reg[31:24] = Segment Table Length (max valid segment index, 0..15 in 24-bit mode)
//       seg_tbl_reg[23:6]  = Segment Table Origin (64-byte aligned real address {STO, 6'b0})
//   - Segment Table Entry (STE, 4-byte word at STO + 4*SX):
//       ste[31:24] = Page Table Length (in 16-entry blocks: valid PX <= {PTL[3:0], 4'hF})
//       ste[23:1]  = Page Table Origin (2-byte aligned real address {PTO, 1'b0})
//       ste[0]     = Segment Invalid bit (1 -> Segment Translation Exception, code 0x0010)
//   - Page Table Entry (PTE, 2-byte halfword at PTO + 2*PX):
//       pte[15:4]  = 12-bit Real Page Frame Address (pa = {pte[15:4], va[11:0]})
//       pte[3]     = Page Invalid bit (1 -> Page Translation Exception, code 0x0011)
//       pte[2:0]   = Reserved/available (ignored)
//   - Associative Array (TLB): 8 entries caching {va[23:12]} -> {pa[23:12]},
//     round-robin replacement, cleared synchronously on tlb_purge or reset.

`ifndef IBM_S360_DAT_SV
`define IBM_S360_DAT_SV

`timescale 1ns/1ps

module ibm_s360_dat #(
    parameter logic [23:0] MEM_SIZE_BYTES = 24'h02_0000,
    parameter int          TLB_ENTRIES    = 8
) (
    input  logic        clk,
    input  logic        rst_n,

    // Control interface (from PSW / Control Register 0)
    input  logic        dat_enable,    // PSW relocate/translate mode bit
    input  logic [31:0] seg_tbl_reg,   // Control Register 0: [31:24]=STL, [23:6]=STO
    input  logic        tlb_purge,     // Purge all associative array entries

    // Translation request / response
    input  logic        req_valid,
    input  logic [23:0] va,
    output logic        resp_valid,    // High when pa or exc_valid is ready
    output logic [23:0] pa,
    output logic        tlb_hit,       // 1 if satisfied directly from associative array
    output logic        exc_valid,
    output logic [15:0] exc_code,      // 0x0005 Addressing, 0x0010 Segment, 0x0011 Page

    // Physical storage read port for 2-level table walk (word-aligned read)
    output logic        tbl_mem_req,
    output logic [23:0] tbl_mem_addr,
    input  logic [31:0] tbl_mem_rdata
);

  localparam logic [15:0] CODE_ADDR_EXC = 16'h0005;
  localparam logic [15:0] CODE_SEG_EXC  = 16'h0010;
  localparam logic [15:0] CODE_PAGE_EXC = 16'h0011;
  localparam int          TLB_IDX_W     = $clog2(TLB_ENTRIES);

  typedef enum logic [1:0] {
    D_IDLE = 2'd0,
    D_STE  = 2'd1,
    D_PTE  = 2'd2,
    D_DONE = 2'd3
  } dat_state_e;

  dat_state_e state;

  // 8-entry Associative Array (TLB)
  logic [TLB_ENTRIES-1:0] tlb_valid_q;
  logic [11:0]            tlb_vtag_q [0:TLB_ENTRIES-1];
  logic [11:0]            tlb_ptag_q [0:TLB_ENTRIES-1];
  logic [TLB_IDX_W-1:0]   tlb_repl_q;

  // Latched walk state
  logic [23:0] va_q;
  logic [23:0] pto_q;
  logic [23:0] pa_q;
  logic        exc_valid_q;
  logic [15:0] exc_code_q;

  // Combinational TLB lookup for incoming va
  logic        tlb_match;
  logic [11:0] tlb_match_ptag;
  always_comb begin
    tlb_match      = 1'b0;
    tlb_match_ptag = 12'd0;
    for (int i = 0; i < TLB_ENTRIES; i++) begin
      if (tlb_valid_q[i] && (tlb_vtag_q[i] == va[23:12])) begin
        tlb_match      = 1'b1;
        tlb_match_ptag = tlb_ptag_q[i];
      end
    end
  end

  // Table address calculations
  logic [23:0] sto_base;
  logic [7:0]  stl_val;
  logic [23:0] ste_addr;
  logic [23:0] pte_addr;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [15:0] pte_half;
  logic [5:0]  seg_tbl_reg_lo_unused;
  assign seg_tbl_reg_lo_unused = seg_tbl_reg[5:0];
  /* verilator lint_on UNUSEDSIGNAL */

  assign sto_base = {seg_tbl_reg[23:6], 6'b00_0000};
  assign stl_val  = seg_tbl_reg[31:24];
  assign ste_addr = sto_base + {18'd0, va_q[23:20], 2'b00};
  assign pte_addr = pto_q + {15'd0, va_q[19:12], 1'b0};
  assign pte_half = pte_addr[1] ? tbl_mem_rdata[15:0] : tbl_mem_rdata[31:16];

  // Combinational outputs: 0-cycle bypass when !dat_enable, 0-cycle hit in D_IDLE
  always_comb begin
    tbl_mem_req  = 1'b0;
    tbl_mem_addr = 24'd0;
    resp_valid   = 1'b0;
    pa           = va;
    tlb_hit      = 1'b0;
    exc_valid    = 1'b0;
    exc_code     = 16'd0;

    if (!dat_enable) begin
      resp_valid = req_valid;
      pa         = va;
    end else begin
      case (state)
        D_IDLE: begin
          if (req_valid && !tlb_purge && tlb_match) begin
            resp_valid = 1'b1;
            pa         = {tlb_match_ptag, va[11:0]};
            tlb_hit    = 1'b1;
          end
        end
        D_STE: begin
          if (ste_addr < MEM_SIZE_BYTES) begin
            tbl_mem_req  = 1'b1;
            tbl_mem_addr = {ste_addr[23:2], 2'b00};
          end
        end
        D_PTE: begin
          if (pte_addr < MEM_SIZE_BYTES) begin
            tbl_mem_req  = 1'b1;
            tbl_mem_addr = {pte_addr[23:2], 2'b00};
          end
        end
        D_DONE: begin
          resp_valid = 1'b1;
          pa         = pa_q;
          exc_valid  = exc_valid_q;
          exc_code   = exc_code_q;
        end
        default: ;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state       <= D_IDLE;
      tlb_valid_q <= '0;
      tlb_repl_q  <= '0;
      va_q        <= 24'd0;
      pto_q       <= 24'd0;
      pa_q        <= 24'd0;
      exc_valid_q <= 1'b0;
      exc_code_q  <= 16'd0;
      for (int i = 0; i < TLB_ENTRIES; i++) begin
        tlb_vtag_q[i] <= 12'd0;
        tlb_ptag_q[i] <= 12'd0;
      end
    end else begin
      if (tlb_purge) begin
        tlb_valid_q <= '0;
        tlb_repl_q  <= '0;
      end

      if (!dat_enable) begin
        state       <= D_IDLE;
        exc_valid_q <= 1'b0;
      end else begin
        case (state)
          D_IDLE: begin
            exc_valid_q <= 1'b0;
            if (req_valid && (tlb_purge || !tlb_match)) begin
              va_q <= va;
              // Segment table length check: segment index va[23:20] must be <= stl_val
              if ({4'd0, va[23:20]} > stl_val) begin
                exc_valid_q <= 1'b1;
                exc_code_q  <= CODE_SEG_EXC;
                pa_q        <= 24'd0;
                state       <= D_DONE;
              end else begin
                state <= D_STE;
              end
            end
          end

          D_STE: begin
            if (ste_addr >= MEM_SIZE_BYTES) begin
              exc_valid_q <= 1'b1;
              exc_code_q  <= CODE_ADDR_EXC;
              pa_q        <= 24'd0;
              state       <= D_DONE;
            end else if (tbl_mem_rdata[0]) begin
              // Segment invalid bit set
              exc_valid_q <= 1'b1;
              exc_code_q  <= CODE_SEG_EXC;
              pa_q        <= 24'd0;
              state       <= D_DONE;
            end else begin
              // Page table length in units of 16 entries (0..15 -> 16..256 pages)
              pto_q <= {tbl_mem_rdata[23:1], 1'b0};
              if (va_q[19:16] > tbl_mem_rdata[27:24]) begin
                exc_valid_q <= 1'b1;
                exc_code_q  <= CODE_PAGE_EXC;
                pa_q        <= 24'd0;
                state       <= D_DONE;
              end else begin
                state <= D_PTE;
              end
            end
          end

          D_PTE: begin
            if (pte_addr >= MEM_SIZE_BYTES) begin
              exc_valid_q <= 1'b1;
              exc_code_q  <= CODE_ADDR_EXC;
              pa_q        <= 24'd0;
              state       <= D_DONE;
            end else if (pte_half[3]) begin
              // Page invalid bit set
              exc_valid_q <= 1'b1;
              exc_code_q  <= CODE_PAGE_EXC;
              pa_q        <= 24'd0;
              state       <= D_DONE;
            end else begin
              pa_q        <= {pte_half[15:4], va_q[11:0]};
              exc_valid_q <= 1'b0;
              exc_code_q  <= 16'd0;
              if (!tlb_purge) begin
                tlb_valid_q[tlb_repl_q] <= 1'b1;
                tlb_vtag_q[tlb_repl_q]  <= va_q[23:12];
                tlb_ptag_q[tlb_repl_q]  <= pte_half[15:4];
                tlb_repl_q              <= tlb_repl_q + TLB_IDX_W'(1);
              end
              state <= D_DONE;
            end
          end

          D_DONE: begin
            state <= D_IDLE;
          end

          default: state <= D_IDLE;
        endcase
      end
    end
  end

endmodule

`endif
