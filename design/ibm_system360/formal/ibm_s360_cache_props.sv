// Formal coherence proof for ibm_s360_cache using an anyconst watched address.
module ibm_s360_cache_props (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        count_en,
    input  logic [23:0] req_addr,
    input  logic        req_we,
    input  logic [31:0] req_wdata,
    input  logic [3:0]  req_wbe,
    input  logic [31:0] mem_rdata_free
);

  (* anyconst *) logic [21:0] watch_word;
  logic [31:0] shadow_word_q;

  logic [31:0] mem_rdata;
  assign mem_rdata = (req_addr[23:2] == watch_word) ? shadow_word_q : mem_rdata_free;

  logic [31:0] resp_rdata;
  logic        cache_hit;
  logic [31:0] hit_count, miss_count;
  logic [23:0] mem_addr;
  logic        mem_we;
  logic [31:0] mem_wdata;
  logic [3:0]  mem_wbe;

  ibm_s360_cache #(.LINES(4)) dut (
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

  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (rst_n && mem_we && (mem_addr[23:2] == watch_word)) begin
      for (int b = 0; b < 4; b++) begin
        if (mem_wbe[b]) shadow_word_q[8*b +: 8] <= mem_wdata[8*b +: 8];
      end
    end
  end

  always_comb begin
    if (!f_past_valid) assume (!rst_n);
    else               assume (rst_n);
  end

  always_comb begin
    // Write-through pass-through invariant
    assert (mem_addr == req_addr);
    assert (mem_we == req_we);
    assert (mem_wdata == req_wdata);
    assert (mem_wbe == req_wbe);

    // Exact coherence on any watched address after reset
    if (f_past_valid && (req_addr[23:2] == watch_word)) begin
      assert (resp_rdata == shadow_word_q);
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      if ($past(flush)) begin
        assert (!cache_hit);
      end
      cover (cache_hit && (req_addr[23:2] == watch_word));
      cover (cache_hit && req_we && (req_addr[23:2] == watch_word));
      cover (flush);
    end
  end

endmodule
