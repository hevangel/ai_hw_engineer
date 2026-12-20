// AMD Am29040 4-Kbyte, Two-Way Set-Associative Data Cache (Write-Through)
//
// Contract: Am29040 Data Sheet (Pub # 18459 Rev. B, June 1995) & 29K Programmer's
// Manual (1995) Table 5-1.
//
// Line size: 4 words (16 B, addr[3:2] word offset).
// Sets: 128 (addr[10:4] set index); tag = addr[31:11] (21 bits).
// 2 ways -> 128 x 2 x 16 B = 4,096 B (4 KB).
// Synchronous SRAM arrays (no async reset on data/tag -> Yosys $mem_v2).
// Write-through policy: stores update matching cache line (word/half/byte) AND
// always propagate to external memory; reads allocate on miss and hit in 1 cycle.

module amd_am29040_dcache (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        cd_i,          // 1 = cache disabled
  input  logic        inv_all_i,     // INV / IRETINV: invalidate all lines

  // Lookup port (registered 1-cycle hit check)
  input  logic        lookup_en_i,
  input  logic [31:0] lookup_addr_i,

  output logic        hit_o,
  output logic        hit_way_o,
  output logic [31:0] hit_data_o,

  // Write-through update / miss-fill port
  input  logic        fill_we_i,
  input  logic        fill_done_i,   // commits valid bit on line-fill completion
  input  logic        wt_update_i,   // 1 = write-through hit update to wt_way_i
  input  logic        wt_way_i,
  input  logic [31:0] fill_addr_i,
  input  logic [31:0] fill_data_i
);

  logic [127:0] valid_w0_q;
  logic [127:0] valid_w1_q;
  logic [127:0] repl_q;

  logic [20:0] tag_w0  [0:127];
  logic [20:0] tag_w1  [0:127];
  logic [31:0] data_w0 [0:511];
  logic [31:0] data_w1 [0:511];

  logic [6:0]  l_set, f_set;
  logic [8:0]  l_widx, f_widx;
  logic [20:0] l_tag, f_tag;

  assign l_set  = lookup_addr_i[10:4];
  assign l_widx = lookup_addr_i[10:2];
  assign l_tag  = lookup_addr_i[31:11];

  assign f_set  = fill_addr_i[10:4];
  assign f_widx = fill_addr_i[10:2];
  assign f_tag  = fill_addr_i[31:11];

  logic        l_en_q;
  logic [20:0] l_tag_q;
  logic        l_v0_q, l_v1_q;
  logic [20:0] r_tag0_q, r_tag1_q;
  logic [31:0] r_dat0_q, r_dat1_q;

  logic target_way;
  assign target_way = wt_update_i ? wt_way_i : repl_q[f_set];

  always_ff @(posedge clk) begin
    if (fill_we_i) begin
      if (!target_way) begin
        data_w0[f_widx] <= fill_data_i;
        if (!wt_update_i) tag_w0[f_set] <= f_tag;
      end else begin
        data_w1[f_widx] <= fill_data_i;
        if (!wt_update_i) tag_w1[f_set] <= f_tag;
      end
    end
    r_tag0_q <= tag_w0[l_set];
    r_tag1_q <= tag_w1[l_set];
    r_dat0_q <= data_w0[l_widx];
    r_dat1_q <= data_w1[l_widx];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_w0_q <= 128'd0;
      valid_w1_q <= 128'd0;
      repl_q     <= 128'd0;
      l_en_q     <= 1'b0;
      l_tag_q    <= 21'd0;
      l_v0_q     <= 1'b0;
      l_v1_q     <= 1'b0;
    end else begin
      l_en_q  <= lookup_en_i && !cd_i && !inv_all_i;
      l_tag_q <= l_tag;
      l_v0_q  <= valid_w0_q[l_set];
      l_v1_q  <= valid_w1_q[l_set];

      if (inv_all_i) begin
        valid_w0_q <= 128'd0;
        valid_w1_q <= 128'd0;
      end else if (fill_done_i && !wt_update_i) begin
        if (!repl_q[f_set]) valid_w0_q[f_set] <= 1'b1;
        else                valid_w1_q[f_set] <= 1'b1;
        repl_q[f_set] <= ~repl_q[f_set];
      end
    end
  end

  logic h0, h1;
  assign h0 = l_en_q && !cd_i && l_v0_q && (r_tag0_q == l_tag_q);
  assign h1 = l_en_q && !cd_i && l_v1_q && (r_tag1_q == l_tag_q);

  assign hit_o      = h0 || h1;
  assign hit_way_o  = h1;
  assign hit_data_o = h1 ? r_dat1_q : r_dat0_q;

  logic unused_dc;
  assign unused_dc = (^lookup_addr_i[1:0]) ^ (^fill_addr_i[1:0]);

endmodule
