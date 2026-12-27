// Formal verification harness for ibm_s360_dat (S/360 Model 67 DAT + 8-entry TLB).
module ibm_s360_dat_props (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        dat_enable,
    input  logic [31:0] seg_tbl_reg,
    input  logic        tlb_purge,
    input  logic        req_valid,
    input  logic [23:0] va,
    input  logic [31:0] tbl_mem_rdata
);

  localparam logic [23:0] MEM_SIZE = 24'h02_0000;

  logic        resp_valid;
  logic [23:0] pa;
  logic        tlb_hit;
  logic        exc_valid;
  logic [15:0] exc_code;
  logic        tbl_mem_req;
  logic [23:0] tbl_mem_addr;

  ibm_s360_dat #(
      .MEM_SIZE_BYTES (MEM_SIZE),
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

  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;

  always_comb begin
    if (!f_past_valid) assume (!rst_n);
    else               assume (rst_n);
  end

  // Structural invariants
  always_comb begin
    // Bypass mode: exact identity, never raises exception or requests table memory
    if (!dat_enable) begin
      assert (resp_valid == req_valid);
      assert (pa == va);
      assert (!exc_valid);
      assert (!tbl_mem_req);
      assert (!tlb_hit);
    end
    // Table memory reads are always word-aligned and in range
    if (tbl_mem_req) begin
      assert (tbl_mem_addr < MEM_SIZE);
      assert (tbl_mem_addr[1:0] == 2'b00);
    end
    // TLB hit preserves 12-bit page offset and never raises an exception
    if (tlb_hit) begin
      assert (resp_valid && !exc_valid);
      assert (pa[11:0] == va[11:0]);
    end
    // Exception codes are strictly one of 0x0005, 0x0010, 0x0011 after reset
    if (f_past_valid && exc_valid) begin
      assert (resp_valid);
      assert (exc_code == 16'h0005 || exc_code == 16'h0010 || exc_code == 16'h0011);
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      // tlb_purge prevents a TLB hit on the following cycle
      if ($past(tlb_purge)) begin
        assert (!tlb_hit);
      end

      // Non-vacuity cover points
      cover (dat_enable && tlb_hit);
      cover (dat_enable && resp_valid && !tlb_hit && !exc_valid);
      cover (exc_valid && exc_code == 16'h0010);
      cover (exc_valid && exc_code == 16'h0011);
      cover (exc_valid && exc_code == 16'h0005);
      cover (tbl_mem_req);
    end
  end

endmodule
