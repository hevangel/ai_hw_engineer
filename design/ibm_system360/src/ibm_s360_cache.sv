// IBM System/360 Model 85 / Model 195 — Write-Through High-Speed Buffer Storage (Cache).
//
// Reference:
//   - IBM System/360 Model 85 Functional Characteristics (A22-6916)
//   - IBM System/360 Model 195 Functional Characteristics (GA22-6952)
//
// Implements a write-through direct-mapped buffer storage sitting between the
// CPU storage port and main core storage:
//   - Combinational tag lookup: 0-cycle read hit when valid & tag matches.
//   - Read miss: returns main-storage word and allocates the line on posedge clk.
//   - Write-through: every CPU store updates main storage immediately AND
//     updates the cached word's byte lanes on a tag hit (no stale lines).
//   - Synchronous flush: invalidates all buffer lines (e.g., on reset or
//     channel DMA write coherence).

`ifndef IBM_S360_CACHE_SV
`define IBM_S360_CACHE_SV

`timescale 1ns/1ps

module ibm_s360_cache #(
    parameter int LINES = 64
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        count_en,

    // CPU-side storage port
    input  logic [23:0] req_addr,
    input  logic        req_we,
    input  logic [31:0] req_wdata,
    input  logic [3:0]  req_wbe,
    output logic [31:0] resp_rdata,
    output logic        cache_hit,
    output logic [31:0] hit_count,
    output logic [31:0] miss_count,

    // Main-storage backing port
    output logic [23:0] mem_addr,
    output logic        mem_we,
    output logic [31:0] mem_wdata,
    output logic [3:0]  mem_wbe,
    input  logic [31:0] mem_rdata
);

  localparam int IDX_W = $clog2(LINES);
  localparam int TAG_W = 24 - 2 - IDX_W;

  /* verilator lint_off UNUSEDSIGNAL */
  logic [1:0] req_addr_lo_unused;
  assign req_addr_lo_unused = req_addr[1:0];
  /* verilator lint_on UNUSEDSIGNAL */

  logic [IDX_W-1:0] idx;
  logic [TAG_W-1:0] tag;
  assign idx = req_addr[IDX_W+1 : 2];
  assign tag = req_addr[23 : IDX_W+2];

  logic [LINES-1:0] valid_q;
  logic [TAG_W-1:0] tag_q  [0:LINES-1];
  logic [31:0]      data_q [0:LINES-1];

  logic [31:0] hit_cnt_q;
  logic [31:0] miss_cnt_q;

  logic tag_match;
  assign tag_match  = valid_q[idx] && (tag_q[idx] == tag);
  assign cache_hit  = tag_match && !flush;
  assign resp_rdata = cache_hit ? data_q[idx] : mem_rdata;

  // Write-through to main storage
  assign mem_addr  = req_addr;
  assign mem_we    = req_we;
  assign mem_wdata = req_wdata;
  assign mem_wbe   = req_wbe;

  assign hit_count  = hit_cnt_q;
  assign miss_count = miss_cnt_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      valid_q    <= '0;
      hit_cnt_q  <= 32'd0;
      miss_cnt_q <= 32'd0;
      for (int i = 0; i < LINES; i++) begin
        tag_q[i]  <= '0;
        data_q[i] <= 32'd0;
      end
    end else if (flush) begin
      valid_q <= '0;
    end else begin
      if (req_we) begin
        // Write-through: update cached bytes on hit; no write-allocate on miss
        if (tag_match) begin
          for (int b = 0; b < 4; b++) begin
            if (req_wbe[b]) begin
              data_q[idx][8*b +: 8] <= req_wdata[8*b +: 8];
            end
          end
        end
      end else begin
        // Read: allocate on miss
        if (!tag_match) begin
          valid_q[idx] <= 1'b1;
          tag_q[idx]   <= tag;
          data_q[idx]  <= mem_rdata;
        end
      end

      if (count_en && !req_we) begin
        if (tag_match) hit_cnt_q  <= hit_cnt_q  + 32'd1;
        else           miss_cnt_q <= miss_cnt_q + 32'd1;
      end
    end
  end

endmodule

`endif
