// AMD Am29050 Branch Target Cache (512 bytes: 2 sets x 16 lines x 4 words)
//
// Contract: 1987 Am29050 User's Manual Section 4.2.2 (pp. 4-6..4-9),
// 1990 29K Family Data Book pp. 1-22, 1-44 (CFG.CD delayed), 1-63 (INV/IRETINV).

module amd_am29050_btc (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        invalidate_all_i,
  input  logic        cd_active_i,

  // Lookup on non-sequential fetch (word address [31:2])
  input  logic [29:0] lookup_waddr_i,
  input  logic [1:0]  lookup_space_i, // {SM, RE}
  output logic        hit_o,
  output logic        hit_set_o,
  output logic [3:0]  hit_valid_o,
  output logic [31:0] hit_word0_o,
  output logic [31:0] hit_word1_o,
  output logic [31:0] hit_word2_o,
  output logic [31:0] hit_word3_o,

  // Allocate / fill on non-sequential miss (word address [31:2])
  input  logic        alloc_en_i,
  input  logic [29:0] alloc_waddr_i,
  input  logic [1:0]  alloc_space_i,
  output logic        alloc_set_o,

  input  logic        fill_en_i,
  input  logic        fill_set_i,
  input  logic [4:0]  fill_line_i,
  input  logic [1:0]  fill_word_idx_i,
  input  logic [31:0] fill_insn_i
);

  // 2 sets x 16 lines
  logic [24:0] tag_arr   [0:1][0:31];
  logic [1:0]  space_arr [0:1][0:31];
  logic [3:0]  valid_arr [0:1][0:31];
  logic [31:0] data_arr  [0:1][0:31][0:3];

  // Pseudo-random replacement bit per User's Manual 4.2.2
  logic [7:0] lfsr_q;

  logic [4:0] line_idx;
  assign line_idx = lookup_waddr_i[4:0];

  logic s0_hit, s1_hit;
  assign s0_hit = !cd_active_i &&
                  valid_arr[0][line_idx][0] &&
                  (tag_arr[0][line_idx]   == lookup_waddr_i[29:5]) &&
                  (space_arr[0][line_idx] == lookup_space_i);
  assign s1_hit = !cd_active_i &&
                  valid_arr[1][line_idx][0] &&
                  (tag_arr[1][line_idx]   == lookup_waddr_i[29:5]) &&
                  (space_arr[1][line_idx] == lookup_space_i);

  assign hit_o       = s0_hit || s1_hit;
  assign hit_set_o   = s1_hit && !s0_hit;
  assign hit_valid_o = hit_set_o ? valid_arr[1][line_idx] : valid_arr[0][line_idx];
  assign hit_word0_o = hit_set_o ? data_arr[1][line_idx][0] : data_arr[0][line_idx][0];
  assign hit_word1_o = hit_set_o ? data_arr[1][line_idx][1] : data_arr[0][line_idx][1];
  assign hit_word2_o = hit_set_o ? data_arr[1][line_idx][2] : data_arr[0][line_idx][2];
  assign hit_word3_o = hit_set_o ? data_arr[1][line_idx][3] : data_arr[0][line_idx][3];
  assign alloc_set_o = lfsr_q[0];

  logic [4:0] alloc_line;
  assign alloc_line = alloc_waddr_i[4:0];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      // ASSUMPTION-01: clear BTC on reset for deterministic simulation/formal
      lfsr_q <= 8'hA5;
      for (int s = 0; s < 2; s++) begin
        for (int l = 0; l < 32; l++) begin
          tag_arr[s][l]   <= 25'd0;
          space_arr[s][l] <= 2'd0;
          valid_arr[s][l] <= 4'b0000;
          for (int w = 0; w < 4; w++) begin
            data_arr[s][l][w] <= 32'd0;
          end
        end
      end
    end else begin
      lfsr_q <= {lfsr_q[6:0], lfsr_q[7] ^ lfsr_q[5] ^ lfsr_q[4] ^ lfsr_q[3]};
      if (invalidate_all_i) begin
        for (int s = 0; s < 2; s++) begin
          for (int l = 0; l < 32; l++) begin
            valid_arr[s][l] <= 4'b0000;
          end
        end
      end else begin
        if (alloc_en_i) begin
          tag_arr[alloc_set_o][alloc_line]   <= alloc_waddr_i[29:5];
          space_arr[alloc_set_o][alloc_line] <= alloc_space_i;
          valid_arr[alloc_set_o][alloc_line] <= 4'b0000;
        end
        if (fill_en_i) begin
          data_arr[fill_set_i][fill_line_i][fill_word_idx_i]  <= fill_insn_i;
          valid_arr[fill_set_i][fill_line_i][fill_word_idx_i] <= 1'b1;
        end
      end
    end
  end

endmodule
