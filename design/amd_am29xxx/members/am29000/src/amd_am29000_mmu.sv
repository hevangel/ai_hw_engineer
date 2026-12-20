// AMD Am29000 Memory Management Unit (64-entry TLB, 2-way x 32 lines)
//
// Contract: 1990 29K Family Data Book pp. 1-54..1-56, 1-84..1-88.
// - 128 TLB registers: 0..63 Set 0, 64..127 Set 1; even = Word 0, odd = Word 1.
// - Page sizes PS = 00(1KB), 01(2KB), 10(4KB), 11(8KB).
// - Line index = va[14+PS : 10+PS], VTAG match = va[31 : 15+PS].
// - Usage bit (Word 1 bit 1) shared across both sets of a line.

module amd_am29000_mmu (
  input  logic        clk,
  input  logic        rst_n,

  // TLB register access (MFTLB / MTTLB)
  input  logic [6:0]  tlb_reg_addr_i,
  input  logic        tlb_we_i,
  input  logic [31:0] tlb_wdata_i,
  output logic [31:0] tlb_rdata_o,

  // MMUC configuration
  input  logic [1:0]  ps_i,
  input  logic [7:0]  pid_i,

  // Lookup request (combinational lookup, synchronous LRU/U update on commit)
  input  logic        lookup_en_i,
  input  logic        lookup_is_inst_i,
  input  logic        lookup_is_write_i,
  input  logic        lookup_is_loadset_i,
  input  logic        lookup_eff_sm_i,
  input  logic [31:0] lookup_vaddr_i,

  output logic        hit_o,
  output logic        prot_viol_o,
  output logic [31:0] paddr_o,
  output logic        io_o,
  output logic [1:0]  pgm_o,
  output logic [6:0]  lru_miss_val_o
);

  // 64 entries: [0..31] Set 0, [32..63] Set 1
  logic [31:0] w0 [0:63];
  logic [31:0] w1 [0:63];

  // Combinational read for MFTLB
  logic [5:0] reg_entry;
  assign reg_entry   = tlb_reg_addr_i[6:1];
  assign tlb_rdata_o = tlb_reg_addr_i[0] ? w1[reg_entry] : w0[reg_entry];

  // Lookup decoding
  logic [4:0]  line_idx;
  logic [16:0] vtag_mask;
  logic [21:0] rpn_mask;
  logic [7:0]  eff_tid;

  always_comb begin
    case (ps_i)
      2'b00: begin
        line_idx  = lookup_vaddr_i[14:10];
        vtag_mask = 17'h1FFFF;
        rpn_mask  = 22'h3FFFFF;
      end
      2'b01: begin
        line_idx  = lookup_vaddr_i[15:11];
        vtag_mask = 17'h1FFFE;
        rpn_mask  = 22'h3FFFFE;
      end
      2'b10: begin
        line_idx  = lookup_vaddr_i[16:12];
        vtag_mask = 17'h1FFFC;
        rpn_mask  = 22'h3FFFFC;
      end
      default: begin
        line_idx  = lookup_vaddr_i[17:13];
        vtag_mask = 17'h1FFF8;
        rpn_mask  = 22'h3FFFF8;
      end
    endcase
    eff_tid = lookup_eff_sm_i ? 8'h00 : pid_i;
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] s0_w1, s1_w1;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [31:0] s0_w0, s1_w0;
  assign s0_w0 = w0[{1'b0, line_idx}];
  assign s0_w1 = w1[{1'b0, line_idx}];
  assign s1_w0 = w0[{1'b1, line_idx}];
  assign s1_w1 = w1[{1'b1, line_idx}];

  logic s0_match, s1_match;
  assign s0_match = s0_w0[14] && (s0_w0[7:0] == eff_tid) &&
                    ((s0_w0[31:15] & vtag_mask) == (lookup_vaddr_i[31:15] & vtag_mask));
  assign s1_match = s1_w0[14] && (s1_w0[7:0] == eff_tid) &&
                    ((s1_w0[31:15] & vtag_mask) == (lookup_vaddr_i[31:15] & vtag_mask));

  logic        hit_set;
  logic [5:0]  hit_perms;
  logic [21:0] hit_rpn;
  logic [1:0]  hit_pgm;
  logic        hit_io;
  logic        perm_r, perm_w, perm_x;
  logic [21:0] paddr_rpn_masked;

  always_comb begin
    hit_o     = s0_match || s1_match;
    hit_set   = s1_match && !s0_match;
    hit_perms = hit_set ? s1_w0[13:8]  : s0_w0[13:8];
    hit_rpn   = hit_set ? s1_w1[31:10] : s0_w1[31:10];
    hit_pgm   = hit_set ? s1_w1[7:6]   : s0_w1[7:6];
    hit_io    = hit_set ? s1_w1[0]     : s0_w1[0];

    perm_r = lookup_eff_sm_i ? hit_perms[5] : hit_perms[2];
    perm_w = lookup_eff_sm_i ? hit_perms[4] : hit_perms[1];
    perm_x = lookup_eff_sm_i ? hit_perms[3] : hit_perms[0];

    prot_viol_o = 1'b0;
    if (hit_o) begin
      if (lookup_is_inst_i) begin
        prot_viol_o = !perm_x;
      end else if (lookup_is_loadset_i) begin
        prot_viol_o = !(perm_r && perm_w);
      end else if (lookup_is_write_i) begin
        prot_viol_o = !perm_w;
      end else begin
        prot_viol_o = !perm_r;
      end
    end

    paddr_rpn_masked = hit_rpn & rpn_mask;
    case (ps_i)
      2'b00:   paddr_o = {paddr_rpn_masked,       lookup_vaddr_i[9:0]};
      2'b01:   paddr_o = {paddr_rpn_masked[21:1], lookup_vaddr_i[10:0]};
      2'b10:   paddr_o = {paddr_rpn_masked[21:2], lookup_vaddr_i[11:0]};
      default: paddr_o = {paddr_rpn_masked[21:3], lookup_vaddr_i[12:0]};
    endcase

    io_o           = hit_io;
    pgm_o          = hit_pgm;
    lru_miss_val_o = {s0_w1[1], line_idx, 1'b0};
  end

  // Synchronous updates: reset, MTTLB, Usage bit on hit
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      // ASSUMPTION-01: initialize TLB entries to 0 on reset for deterministic simulation/formal
      for (int i = 0; i < 64; i++) begin
        w0[i] <= 32'd0;
        w1[i] <= 32'd0;
      end
    end else begin
      if (lookup_en_i && hit_o) begin
        // Usage bit = least-recently-used set = ~hit_set (shared across both sets in line)
        w1[{1'b0, line_idx}][1] <= ~hit_set;
        w1[{1'b1, line_idx}][1] <= ~hit_set;
      end
      if (tlb_we_i) begin
        if (!tlb_reg_addr_i[0]) begin
          w0[reg_entry] <= tlb_wdata_i;
        end else begin
          // Word 1 reserved bits [9:8] and [5:2] read as 0 (p. 1-54)
          w1[reg_entry] <= tlb_wdata_i & 32'hFFFF_FCC3;
          // Usage bit shared between Set 0 and Set 1 of the same line
          w1[{1'b0, tlb_reg_addr_i[5:1]}][1] <= tlb_wdata_i[1];
          w1[{1'b1, tlb_reg_addr_i[5:1]}][1] <= tlb_wdata_i[1];
        end
      end
    end
  end

endmodule
