// Formal properties for ibm_s360_m20_cpu (Model 20 16-bit CPU).
module ibm_s360_m20_cpu_props (
    input logic        clk,
    input logic        rst_n,
    input logic        sys_reset,
    input logic        run_en,
    input logic [7:0]  mem_rdata,
    input logic        mem_ack,
    input logic [7:0]  io_rdata,
    input logic        io_ack,
    input logic        io_busy
);

  logic        mem_req, mem_we;
  logic [15:0] mem_addr;
  logic [7:0]  mem_wdata;
  logic        io_req, io_we;
  logic [7:0]  io_dev, io_wdata;
  logic [31:0] psw_out, insn_count;
  logic        wait_state, prog_check;
  logic [15:0] gpr_r8, gpr_r9, gpr_r10, gpr_r11, gpr_r12, gpr_r13, gpr_r14, gpr_r15;

  ibm_s360_m20_cpu #(.MEM_BYTES(4096)) dut (
      .clk        (clk),
      .rst_n      (rst_n),
      .sys_reset  (sys_reset),
      .run_en     (run_en),
      .mem_req    (mem_req),
      .mem_we     (mem_we),
      .mem_addr   (mem_addr),
      .mem_wdata  (mem_wdata),
      .mem_rdata  (mem_rdata),
      .mem_ack    (mem_ack),
      .io_req     (io_req),
      .io_we      (io_we),
      .io_dev     (io_dev),
      .io_wdata   (io_wdata),
      .io_rdata   (io_rdata),
      .io_ack     (io_ack),
      .io_busy    (io_busy),
      .psw_out    (psw_out),
      .wait_state (wait_state),
      .prog_check (prog_check),
      .insn_count (insn_count),
      .gpr_r8     (gpr_r8),
      .gpr_r9     (gpr_r9),
      .gpr_r10    (gpr_r10),
      .gpr_r11    (gpr_r11),
      .gpr_r12    (gpr_r12),
      .gpr_r13    (gpr_r13),
      .gpr_r14    (gpr_r14),
      .gpr_r15    (gpr_r15)
  );

`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;

  always @(posedge clk) begin
    f_past_valid <= 1'b1;

    if (!f_past_valid) begin
      assume (!rst_n);
    end else begin
      // 1. After reset or sys_reset, PSW, GPRs, prog_check, and insn_count are zeroed.
      if (!$past(rst_n) || $past(sys_reset)) begin
        assert (psw_out == 32'h0000_0000);
        assert (insn_count == 32'd0);
        assert (!prog_check);
        assert (!wait_state);
        assert (gpr_r8 == 16'd0 && gpr_r15 == 16'd0);
      end

      // 2. Memory and I/O requests are mutually exclusive.
      assert (!(mem_req && io_req));

      // 3. No spurious memory write when mem_req is low.
      if (!mem_req) assert (!mem_we);

      // 4. Instruction counter is monotonic when not reset.
      if ($past(rst_n) && !$past(sys_reset) && rst_n && !sys_reset) begin
        assert (insn_count >= $past(insn_count));
      end

      // 5. Cover: retire at least one instruction and also reach prog_check.
      cover (rst_n && !sys_reset && insn_count == 32'd1);
      cover (rst_n && !sys_reset && prog_check);
    end
  end
`endif

endmodule
