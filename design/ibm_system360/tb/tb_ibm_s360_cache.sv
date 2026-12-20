// Self-checking unit testbench for ibm_s360_cache (Model 85/195 buffer storage).
`timescale 1ns/1ps

module tb_ibm_s360_cache;

  logic clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst_n;
  logic        flush;
  logic        count_en;
  logic [23:0] req_addr;
  logic        req_we;
  logic [31:0] req_wdata;
  logic [3:0]  req_wbe;
  logic [31:0] resp_rdata;
  logic        cache_hit;
  logic [31:0] hit_count, miss_count;

  /* verilator lint_off UNUSEDSIGNAL */
  logic [23:0] mem_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  logic        mem_we;
  logic [31:0] mem_wdata;
  logic [3:0]  mem_wbe;
  logic [31:0] mem_rdata;

  logic [31:0] main_mem [0:1023];
  assign mem_rdata = main_mem[mem_addr[11:2]];
  always @(posedge clk) begin
    if (rst_n && mem_we) begin
      for (int b = 0; b < 4; b++) begin
        if (mem_wbe[b]) main_mem[mem_addr[11:2]][8*b +: 8] <= mem_wdata[8*b +: 8];
      end
    end
  end

  ibm_s360_cache #(.LINES(16)) dut (
      .clk        (clk),
      .rst_n      (rst_n),
      .flush      (flush),
      .count_en   (count_en),
      .req_addr   (req_addr),
      .req_we     (req_we),
      .req_wdata  (req_wdata),
      .req_wbe    (req_wbe),
      .resp_rdata (resp_rdata),
      .cache_hit  (cache_hit),
      .hit_count  (hit_count),
      .miss_count (miss_count),
      .mem_addr   (mem_addr),
      .mem_we     (mem_we),
      .mem_wdata  (mem_wdata),
      .mem_wbe    (mem_wbe),
      .mem_rdata  (mem_rdata)
  );

  int checks = 0, errors = 0;
  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  initial begin
    rst_n = 1'b0; flush = 1'b0; count_en = 1'b1;
    req_addr = 24'd0; req_we = 1'b0; req_wdata = 32'd0; req_wbe = 4'hF;
    for (int i = 0; i < 1024; i++) main_mem[i] = 32'hA000_0000 + i;
    repeat (2) @(posedge clk);
    #1;
    rst_n = 1'b1;

    // Cold read miss -> fills line 4
    req_addr = 24'h00_0010; req_we = 1'b0;
    #1;
    check(!cache_hit && resp_rdata === 32'hA000_0004, "Cold read misses and returns main storage word");
    @(posedge clk); #1;
    check(cache_hit && resp_rdata === 32'hA000_0004, "Second read hits in buffer storage");
    @(posedge clk); #1;

    // Write-through partial byte update on hit
    req_we = 1'b1; req_wdata = 32'h00BB_0000; req_wbe = 4'b0100;
    @(posedge clk); #1;
    req_we = 1'b0; #1;
    check(cache_hit && resp_rdata === 32'hA0BB_0004, "Write-through updated cached byte lane");
    check(main_mem[4] === 32'hA0BB_0004, "Write-through updated main storage word");

    // Tag conflict evicts line 4 (0x0050 maps to same index 4 for 16 lines)
    req_addr = 24'h00_0050;
    #1;
    check(!cache_hit && resp_rdata === 32'hA000_0014, "Conflicting tag misses and returns new word");
    @(posedge clk); #1;
    check(cache_hit && resp_rdata === 32'hA000_0014, "Conflicting tag allocated in line 4");

    // Flush invalidates all lines
    flush = 1'b1; @(posedge clk); #1; flush = 1'b0; #1;
    check(!cache_hit, "Flush invalidated buffer storage");
    check(hit_count >= 32'd1 && miss_count >= 32'd2, "Hit and miss counters incremented");

    if (errors == 0) begin
      $display("IBM S360 M18 CACHE TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 M18 CACHE TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "cache testbench failures");
    end
  end

endmodule
