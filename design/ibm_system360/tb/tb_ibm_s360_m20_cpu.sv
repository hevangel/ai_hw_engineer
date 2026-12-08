// Self-checking unit testbench for ibm_s360_m20_cpu (IBM System/360 Model 20 16-bit CPU).
`timescale 1ns/1ps

module tb_ibm_s360_m20_cpu;

  logic clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst_n;
  logic        sys_reset;
  logic        run_en;

  logic        mem_req, mem_we, mem_ack;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [15:0] mem_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [7:0]  mem_wdata, mem_rdata;

  logic        io_req, io_we, io_ack, io_busy;
  logic [7:0]  io_dev, io_wdata, io_rdata;

  logic [31:0] psw_out, insn_count;
  logic        wait_state, prog_check;
  logic [15:0] gpr_r8, gpr_r9, gpr_r10, gpr_r11, gpr_r12, gpr_r13, gpr_r14, gpr_r15;

  logic [7:0] ram [0:16383];

  always_ff @(posedge clk) begin
    mem_ack <= 1'b0;
    if (rst_n && mem_req) begin
      mem_ack <= 1'b1;
      if (mem_we) ram[mem_addr[13:0]] <= mem_wdata;
      else        mem_rdata           <= ram[mem_addr[13:0]];
    end
  end

  // Simple 2203 printer capture buffer + 2560 MFCM reader stub
  logic [7:0] prt_buf [0:15];
  int         prt_len;
  logic [7:0] card_data [0:3];
  int         card_pos;

  always_ff @(posedge clk) begin
    io_ack <= 1'b0;
    if (!rst_n) begin
      prt_len  <= 0;
      card_pos <= 0;
      io_rdata <= 8'h00;
      io_busy  <= 1'b0;
    end else if (io_req) begin
      io_ack <= 1'b1;
      if (io_we && io_dev == 8'h0E) begin
        if (prt_len < 16) prt_buf[prt_len] <= io_wdata;
        prt_len <= prt_len + 1;
      end else if (!io_we && io_dev == 8'h0C) begin
        io_rdata <= (card_pos < 4) ? card_data[card_pos] : 8'h40;
        card_pos <= card_pos + 1;
      end
    end
  end

  ibm_s360_m20_cpu #(.MEM_BYTES(16384)) dut (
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

  int checks = 0, errors = 0;
  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic put_h(input logic [13:0] addr, input logic [15:0] val);
    ram[addr]       = val[15:8];
    ram[addr+14'd1] = val[7:0];
  endtask

  task automatic put_w(input logic [13:0] addr, input logic [31:0] val);
    ram[addr]       = val[31:24];
    ram[addr+14'd1] = val[23:16];
    ram[addr+14'd2] = val[15:8];
    ram[addr+14'd3] = val[7:0];
  endtask

  task automatic run_until_wait(input int max_cyc);
    int c;
    for (c = 0; c < max_cyc; c++) begin
      @(posedge clk);
      if (wait_state || prog_check) return;
    end
  endtask

  initial begin
    for (int i = 0; i < 16384; i++) ram[i] = 8'h00;
    card_data[0] = 8'hC8; // EBCDIC 'H'
    card_data[1] = 8'hC9; // EBCDIC 'I'
    card_data[2] = 8'h40;
    card_data[3] = 8'h40;

    // Wait PSW at 0x0200 (state bit 1 = Wait = 0x2 -> 0x0020_0000)
    put_w(14'h0200, 32'h0020_0000);
    // SVC New PSW at 0x0020 -> jumps to 0x0140
    put_w(14'h0020, 32'h0000_0140);
    // Data halfwords at 0x0210 = 0x002A (42), 0x0212 = 0x0008 (8)
    put_h(14'h0210, 16'h002A);
    put_h(14'h0212, 16'h0008);
    // Source string at 0x0220: "M20!" (EBCDIC D4 F2 F0 5A)
    ram[14'h0220] = 8'hD4; ram[14'h0221] = 8'hF2;
    ram[14'h0222] = 8'hF0; ram[14'h0223] = 8'h5A;

    put_w(14'h0000, 32'h47F0_0030); // BC 15,0x0030
    // Program at 0x0030:
    put_w(14'h0030, 32'h4180_0210); // LA  R8,0x0210
    put_w(14'h0034, 32'h4890_8000); // LH  R9,0(0,R8)  -> 42
    put_w(14'h0038, 32'h4A90_8002); // AH  R9,2(0,R8)  -> 50
    put_w(14'h003C, 32'h4090_8004); // STH R9,4(0,R8)  -> [0x0214]=50
    put_w(14'h0040, 32'h4DE0_0100); // BAS R14,0x0100  -> R14=0x0044
    put_w(14'h0044, 32'hD203_0230); put_h(14'h0048, 16'h0220); // MVC 0x0230(4),0x0220
    put_w(14'h004A, 32'hD503_0230); put_h(14'h004E, 16'h0220); // CLC 0x0230(4),0x0220 -> CC=0
    put_w(14'h0050, 32'h9CD4_000E); // I/O write 'M' (0xD4) to 2203 printer (0x0E)
    put_w(14'h0054, 32'h9CF2_000E); // I/O write '2' (0xF2) to 2203 printer (0x0E)
    put_w(14'h0058, 32'h9D00_000C); // I/O read from 2560 MFCM (0x0C) -> R8 low byte = 'H' (0xC8)
    put_h(14'h005C, 16'h0A07);      // SVC 7 -> jumps to 0x0140

    // Subroutine at 0x0100: R10 = R9 + R9 = 100, then BCR 15,R14
    put_h(14'h0100, 16'h18A9);      // LR  R10,R9
    put_h(14'h0102, 16'h1AA9);      // AR  R10,R9 (100)
    put_h(14'h0104, 16'h07FE);      // BCR 15,R14

    // SVC handler at 0x0140: LA R11,0x0077; LPSW 0x0200 (enter Wait)
    put_w(14'h0140, 32'h41B0_0077); // LA R11,0x0077
    put_w(14'h0144, 32'h8200_0200); // LPSW 0x0200

    rst_n = 1'b0; sys_reset = 1'b0; run_en = 1'b0;
    repeat (3) @(posedge clk);
    #1; rst_n = 1'b1; run_en = 1'b1;

    run_until_wait(5000);
    #1;

    check(wait_state && !prog_check, "Model 20 reached clean Wait state without program check");
    check(gpr_r9 == 16'd50, "LH + AH 16-bit arithmetic computed R9 = 50");
    check({ram[14'h0214], ram[14'h0215]} == 16'd50, "STH stored 16-bit halfword 50 at 0x0214");
    check(gpr_r10 == 16'd100 && gpr_r14 == 16'h0044, "BAS/BCR subroutine call computed R10 = 100 and saved R14 = 0x0044");
    check(ram[14'h0230] == 8'hD4 && ram[14'h0231] == 8'hF2 && ram[14'h0232] == 8'hF0 && ram[14'h0233] == 8'h5A, "MVC copied 4 EBCDIC bytes");
    check(prt_len == 2 && prt_buf[0] == 8'hD4 && prt_buf[1] == 8'hF2, "Integrated 2203 printer I/O captured 'M2'");
    check(gpr_r8[7:0] == 8'hC8, "Integrated 2560 MFCM reader I/O loaded 'H' into R8");
    check(gpr_r11 == 16'h0077 && ram[14'h0010] == 8'h07, "SVC 7 saved old PSW with code 7 at 0x0010 and ran handler");
    check(insn_count == 32'd17, "Exact instruction count retired (17)");

    // Test invalid register R1..R7 raises prog_check
    sys_reset = 1'b1; @(posedge clk); #1; sys_reset = 1'b0;
    put_h(14'h0000, 16'h1819); // LR R1,R9 (invalid on Model 20!)
    run_until_wait(200); #1;
    check(prog_check, "Referencing non-existent Model 20 register R1 triggers program check");

    if (errors == 0) begin
      $display("IBM S360 MODEL 20 CPU TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 MODEL 20 CPU TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "Model 20 CPU testbench failures");
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic _unused_ok;
  assign _unused_ok = &{1'b0, psw_out, gpr_r8[15:8], gpr_r12, gpr_r13, gpr_r15};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule
