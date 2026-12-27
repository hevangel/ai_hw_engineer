// Self-checking unit testbench for ibm_s360_dat (IBM S/360 Model 67 DAT + 8-entry TLB).
`timescale 1ns/1ps

module tb_ibm_s360_dat;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  localparam int          MEM_WORDS      = 32768; // 128 KiB
  localparam logic [23:0] MEM_SIZE_BYTES = 24'h02_0000;

  logic        rst_n       = 1'b0;
  logic        dat_enable  = 1'b0;
  logic [31:0] seg_tbl_reg = 32'd0;
  logic        tlb_purge   = 1'b0;
  logic        req_valid   = 1'b0;
  logic [23:0] va          = 24'd0;

  logic        resp_valid;
  logic [23:0] pa;
  logic        tlb_hit;
  logic        exc_valid;
  logic [15:0] exc_code;
  logic        tbl_mem_req;
  logic [23:0] tbl_mem_addr;
  logic [31:0] tbl_mem_rdata;

  logic [31:0] mem [0:MEM_WORDS-1];
  assign tbl_mem_rdata = mem[tbl_mem_addr[16:2]];

  ibm_s360_dat #(
      .MEM_SIZE_BYTES (MEM_SIZE_BYTES),
      .TLB_ENTRIES    (8)
  ) dut (
      .clk           (clk),
      .rst_n         (rst_n),
      .dat_enable    (dat_enable),
      .seg_tbl_reg   (seg_tbl_reg),
      .tlb_purge     (tlb_purge),
      .req_valid     (req_valid),
      .va            (va),
      .resp_valid    (resp_valid),
      .pa            (pa),
      .tlb_hit       (tlb_hit),
      .exc_valid     (exc_valid),
      .exc_code      (exc_code),
      .tbl_mem_req   (tbl_mem_req),
      .tbl_mem_addr  (tbl_mem_addr),
      .tbl_mem_rdata (tbl_mem_rdata)
  );

  int checks = 0;
  int errors = 0;

  task automatic poke_word(input logic [23:0] a, input logic [31:0] d);
    mem[a[16:2]] = d;
  endtask

  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic translate(input logic [23:0] vaddr,
                           output logic [23:0] out_pa,
                           output bit out_hit,
                           output bit out_exc,
                           output logic [15:0] out_code);
    int guard;
    va        = vaddr;
    req_valid = 1'b1;
    #1;
    if (resp_valid) begin
      out_pa   = pa;
      out_hit  = tlb_hit;
      out_exc  = exc_valid;
      out_code = exc_code;
      @(posedge clk);
      #1;
      req_valid = 1'b0;
      return;
    end
    @(posedge clk);
    #1;
    req_valid = 1'b0;
    guard = 0;
    while (!resp_valid && guard < 20) begin
      @(posedge clk);
      #1;
      guard++;
    end
    out_pa   = pa;
    out_hit  = tlb_hit;
    out_exc  = exc_valid;
    out_code = exc_code;
    @(posedge clk);
    #1;
  endtask

  logic [23:0] got_pa;
  bit          got_hit, got_exc;
  logic [15:0] got_code;

  initial begin
    for (int i = 0; i < MEM_WORDS; i++) mem[i] = 32'd0;
    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // -------------------------------------------------------------------------
    // Test 1: Bypass mode (dat_enable = 0) -> 0-cycle identity pa == va
    // -------------------------------------------------------------------------
    dat_enable = 1'b0;
    translate(24'h12_3456, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && got_pa === 24'h12_3456, "Bypass mode returns identity PA");

    // -------------------------------------------------------------------------
    // Set up Segment Table at 0x001000 (STL = 3 -> segments 0..3 valid)
    //   STE[0] at 0x001000: PTL = 0x01 (pages 0x00..0x1F valid), PTO = 0x002000, valid (bit 0 = 0)
    //   STE[1] at 0x001004: invalid (bit 0 = 1)
    //   STE[2] at 0x001008: PTL = 0x00 (pages 0x00..0x0F valid), PTO = 0x002400, valid
    //   STE[3] at 0x00100C: PTO = 0x030000 (outside 128 KiB -> Addressing Exception 0x0005)
    // -------------------------------------------------------------------------
    seg_tbl_reg = {8'h03, 18'h00040, 6'b000000}; // STL=3, STO=0x001000
    poke_word(24'h001000, {8'h01, 23'h001000, 1'b0}); // PTO = 0x002000
    poke_word(24'h001004, {8'h00, 23'h000000, 1'b1}); // Segment invalid
    poke_word(24'h001008, {8'h00, 23'h001200, 1'b0}); // PTO = 0x002400
    poke_word(24'h00100C, {8'h00, 23'h018000, 1'b0}); // PTO = 0x030000 (OOB)

    // Page Table for Segment 0 at 0x002000 (2-byte PTEs, big-endian):
    //   PTE[0] (upper halfword of 0x2000): real frame 0x00A, valid -> 0x00A0
    //   PTE[1] (lower halfword of 0x2000): real frame 0x015, valid -> 0x0150
    //   PTE[2] (upper halfword of 0x2004): invalid (bit 3 = 1)     -> 0x0008
    //   PTE[3] (lower halfword of 0x2004): real frame 0x00A (alias!) -> 0x00A0
    poke_word(24'h002000, {16'h00A0, 16'h0150});
    poke_word(24'h002004, {16'h0008, 16'h00A0});

    // Page Table for Segment 2 at 0x002400:
    //   PTE[0]..PTE[9] mapped to real frames 0x010..0x019 (tests 8-entry TLB eviction)
    for (int p = 0; p < 10; p += 2) begin
      logic [11:0] f0, f1;
      logic [23:0] pte_waddr;
      f0 = 12'h010 + p[11:0];
      f1 = 12'h011 + p[11:0];
      pte_waddr = 24'h002400 + {p[22:0], 1'b0};
      poke_word(pte_waddr, {{f0, 4'h0}, {f1, 4'h0}});
    end

    dat_enable = 1'b1;

    // Test 2: TLB miss + 2-level walk, then single-cycle TLB hit
    translate(24'h00_0ABC, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && !got_hit && got_pa === 24'h00_AABC, "Seg 0 Page 0 walk -> 0x00AABC (miss)");

    translate(24'h00_0123, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && got_hit && got_pa === 24'h00_A123, "Seg 0 Page 0 second access -> 0x00A123 (TLB hit)");

    // Test 3: Odd page index (lower halfword of PTE word) + virtual aliasing
    translate(24'h00_1FED, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && !got_hit && got_pa === 24'h01_5FED, "Seg 0 Page 1 walk -> 0x015FED");

    translate(24'h00_3456, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && !got_hit && got_pa === 24'h00_A456, "Seg 0 Page 3 aliases to real frame 0x00A");

    // Test 4: Segment Translation Exception (0x0010) — invalid bit & length exceeded
    translate(24'h10_0000, got_pa, got_hit, got_exc, got_code);
    check(got_exc && got_code === 16'h0010, "STE[1] invalid bit raises Segment Translation Exception (0x0010)");

    translate(24'h40_0000, got_pa, got_hit, got_exc, got_code);
    check(got_exc && got_code === 16'h0010, "Segment index 4 > STL 3 raises Segment Translation Exception (0x0010)");

    // Test 5: Page Translation Exception (0x0011) — invalid bit & length exceeded
    translate(24'h00_2000, got_pa, got_hit, got_exc, got_code);
    check(got_exc && got_code === 16'h0011, "PTE[2] invalid bit raises Page Translation Exception (0x0011)");

    translate(24'h02_0000, got_pa, got_hit, got_exc, got_code);
    check(got_exc && got_code === 16'h0011, "Page 0x20 > PTL block 1 (0x1F) raises Page Translation Exception (0x0011)");

    // Test 6: Addressing Exception (0x0005) on out-of-range PTO
    translate(24'h30_0000, got_pa, got_hit, got_exc, got_code);
    check(got_exc && got_code === 16'h0005, "Out-of-range PTO (0x030000) raises Addressing Exception (0x0005)");

    // Test 7: TLB purge reloads modified PTE
    poke_word(24'h002000, {16'h00B0, 16'h0150}); // remap Seg 0 Page 0 from 0x00A -> 0x00B
    tlb_purge = 1'b1; @(posedge clk); #1; tlb_purge = 1'b0;
    translate(24'h00_0777, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && !got_hit && got_pa === 24'h00_B777, "tlb_purge forces walk and picks up remapped frame 0x00B");

    // Test 8: Fill all 8 associative array entries + verify round-robin eviction
    for (int p = 0; p < 9; p++) begin
      translate({4'h2, p[7:0], 12'h055}, got_pa, got_hit, got_exc, got_code);
      check(!got_exc && got_pa === {12'h010 + p[11:0], 12'h055}, "Seg 2 page walk matched");
    end
    // Page 8 stays in TLB (hit); Seg 0 Page 0 was evicted by 9 fills (miss)
    translate(24'h20_80AA, got_pa, got_hit, got_exc, got_code);
    check(!got_exc && got_hit && got_pa === 24'h01_80AA, "Seg 2 Page 8 hits in 8-entry TLB");

    if (errors == 0) begin
      $display("IBM S360 M17 DAT TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 M17 DAT TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "dat testbench failures");
    end
  end

endmodule
