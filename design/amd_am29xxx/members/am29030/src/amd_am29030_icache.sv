// AMD Am29030 (8 KB 2-way) / Am29035 (4 KB direct-mapped) Instruction Cache
//
// Contract: Am29030/Am29035 Data Sheet (Pub # 18150 Rev. A, Aug 1993) and
// Evaluating and Programming the 29K RISC Family (1995), Section 1.5 & Table 5-1.
//
// Line size: 4 words (16 bytes, addr[3:2] word offset).
// Sets: 256 (addr[11:4] set index); tag = {ireqt_i, addr[31:12]} (21 bits).
// Am29030 (IS_29035=0): 2 ways -> 256 x 2 x 16 B = 8,192 B (8 KB).
// Am29035 (IS_29035=1): 1 way  -> 256 x 1 x 16 B = 4,096 B (4 KB).

module amd_am29030_icache #(
  parameter bit IS_29035 = 1'b0
) (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        cd_i,         // CFG.CD: 1 = cache disabled
  input  logic        inv_all_i,    // INV / IRETINV: invalidate all lines

  // Lookup port (registered 1-cycle hit check from req_valid_i)
  input  logic        lookup_en_i,
  input  logic [31:0] lookup_addr_i,
  input  logic        lookup_re_i,

  output logic        hit_o,
  output logic [31:0] hit_data_o,

  // Fill port (writes 1 word into target set/way/word; commits valid on fill_done_i)
  input  logic        fill_we_i,
  input  logic        fill_done_i,
  input  logic [31:0] fill_addr_i,
  input  logic        fill_re_i,
  input  logic [31:0] fill_data_i
);

  // Valid bits (resettable) and replacement bit per set
  logic [255:0] valid_w0_q;
  logic [255:0] valid_w1_q;
  logic [255:0] repl_q;

  // Synchronous SRAM arrays (no reset -> infers block RAM in Yosys)
  logic [20:0] tag_w0  [0:255];
  logic [20:0] tag_w1  [0:255];
  logic [31:0] data_w0 [0:1023];
  logic [31:0] data_w1 [0:1023];

  logic [7:0]  l_set, f_set;
  logic [9:0]  l_widx, f_widx;
  logic [20:0] l_tag, f_tag;

  assign l_set  = lookup_addr_i[11:4];
  assign l_widx = lookup_addr_i[11:2];
  assign l_tag  = {lookup_re_i, lookup_addr_i[31:12]};

  assign f_set  = fill_addr_i[11:4];
  assign f_widx = fill_addr_i[11:2];
  assign f_tag  = {fill_re_i, fill_addr_i[31:12]};

  // Registered lookup outputs (1-cycle synchronous SRAM read)
  logic        l_en_q;
  logic [20:0] l_tag_q;
  logic        l_v0_q, l_v1_q;
  logic [20:0] r_tag0_q, r_tag1_q;
  logic [31:0] r_dat0_q, r_dat1_q;

  logic fill_way;
  assign fill_way = IS_29035 ? 1'b0 : repl_q[f_set];

  always_ff @(posedge clk) begin
    if (fill_we_i) begin
      if (!fill_way) begin
        data_w0[f_widx] <= fill_data_i;
        tag_w0[f_set]   <= f_tag;
      end else begin
        data_w1[f_widx] <= fill_data_i;
        tag_w1[f_set]   <= f_tag;
      end
    end
    r_tag0_q <= tag_w0[l_set];
    r_tag1_q <= tag_w1[l_set];
    r_dat0_q <= data_w0[l_widx];
    r_dat1_q <= data_w1[l_widx];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_w0_q <= 256'd0;
      valid_w1_q <= 256'd0;
      repl_q     <= 256'd0;
      l_en_q     <= 1'b0;
      l_tag_q    <= 21'd0;
      l_v0_q     <= 1'b0;
      l_v1_q     <= 1'b0;
    end else begin
      l_en_q  <= lookup_en_i && !cd_i && !inv_all_i;
      l_tag_q <= l_tag;
      l_v0_q  <= valid_w0_q[l_set];
      l_v1_q  <= IS_29035 ? 1'b0 : valid_w1_q[l_set];

      if (inv_all_i) begin
        valid_w0_q <= 256'd0;
        valid_w1_q <= 256'd0;
      end else if (fill_done_i) begin
        if (!fill_way) valid_w0_q[f_set] <= 1'b1;
        else           valid_w1_q[f_set] <= 1'b1;
        if (!IS_29035) repl_q[f_set] <= ~repl_q[f_set];
      end
    end
  end

  logic h0, h1;
  assign h0 = l_en_q && !cd_i && l_v0_q && (r_tag0_q == l_tag_q);
  assign h1 = !IS_29035 && l_en_q && !cd_i && l_v1_q && (r_tag1_q == l_tag_q);

  assign hit_o      = h0 || h1;
  assign hit_data_o = h1 ? r_dat1_q : r_dat0_q;

  logic unused_ic;
  assign unused_ic = (^lookup_addr_i[1:0]) ^ (^fill_addr_i[1:0]);

endmodule
