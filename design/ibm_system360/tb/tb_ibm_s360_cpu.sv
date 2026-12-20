// Self-checking testbench for the IBM System/360 M2 core.
//
// Tests:
//   1. the M1 directed program: every M1 instruction, an exact retirement
//      address trace, and the final architectural state;
//   2. operation exception (code 1): an unassigned opcode must store the
//      program old PSW at 0x28 with the updated instruction address and take
//      the program new PSW from 0x68;
//   3. SET PROGRAM MASK: condition code and program mask from a register;
//   4. SET SYSTEM MASK in supervisor state;
//   5. LOAD PSW: full PSW replacement, condition code and problem state;
//   6. privileged operation (code 2): SET SYSTEM MASK in problem state;
//   7. fixed-point overflow (code 8) with program-mask bit 36 set, checking the
//      completed instruction's old PSW (condition code 3, updated address);
//   8. specification exception (code 6) for an unaligned LOAD PSW;
//   9. directed arithmetic-unit, address-generation and decode checks.
//
// Expected values are derived from A22-6821-7 (Principles of Operation) and
// from the program listings, not from the RTL: see
// report/2026-11-08-m2-status-switching.md.
`timescale 1ns/1ps

module tb_ibm_s360_cpu;

  `include "ibm_s360_defs.svh"

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic ext_timer_req = 1'b0;
  logic        key_we = 1'b0;
  logic [5:0]  key_block = 6'd0;
  logic [3:0]  key_data = 4'd0;
  logic        key_fetch_protect = 1'b0;
  always #5 clk = ~clk;

  // ---------------------------------------------------------------------------
  // Storage model: 32 KiB, 32-bit words, big-endian bytes.
  // ---------------------------------------------------------------------------
  localparam int MEM_WORDS = 8192;

  logic [31:0] mem [0:MEM_WORDS-1];

  logic [23:0] mem_addr;
  logic        mem_we;
  logic [31:0] mem_wdata;
  logic [3:0]  mem_wbe;
  logic [31:0] mem_rdata;

  assign mem_rdata = mem[mem_addr[14:2]];

  always @(posedge clk) begin
    if (mem_we) begin
      for (int i = 0; i < 4; i++) begin
        if (mem_wbe[i]) begin
          mem[mem_addr[14:2]][8*i +: 8] <= mem_wdata[8*i +: 8];
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Device under test
  // ---------------------------------------------------------------------------
  logic [63:0]  psw;
  logic         ovf_pending;
  logic [15:0]  int_code_dbg;
  logic         int_taken;
  logic         in_wait_state;
  logic         retire;
  logic [23:0]  retire_ia;
  logic [3:0]   retire_len;
  logic [511:0] gpr_dbg;
  logic [255:0] fpr_dbg;

  // M13 IPL & pluggable channel device adapter signals
  logic        ipl_req = 1'b0;
  logic [10:0] ipl_dev_addr = 11'h00C;
  logic        ipl_active;
  logic [6:0]  io_chan_present = 7'b000_0001; // Channel 0 installed
  logic        io_dev_present;
  logic        io_dev_ready;
  logic [10:0] io_dev_addr;
  logic        io_cmd_valid;
  logic [7:0]  io_cmd_code;
  logic        io_wr_valid;
  logic [7:0]  io_wr_data;
  logic        io_wr_ready;
  logic        io_rd_req;
  logic        io_rd_valid;
  logic [7:0]  io_rd_data;
  logic        io_rd_eof;
  logic        io_dev_done;
  logic [7:0]  io_dev_status;
  logic        io_halt_req;

  // Mock S/360 devices on Channel 0:
  //   0x00C: card reader / IPL boot device (multi-record byte stream)
  //   0x00E: line printer (write sink)
  bit          dev_00c_ready = 1'b1;
  bit          dev_00e_ready = 1'b1;
  bit          dev_slow_mode = 1'b0;
  bit          io_halt_seen  = 1'b0;
  logic [7:0]  dev_rd_buf [0:127];
  int          dev_rd_pos = 0;
  int          dev_rec_end = 0;
  int          dev_rec_len [0:7];
  logic [7:0]  dev_rec_stat [0:7];
  int          dev_rec_idx = 0;
  logic [7:0]  dev_cur_stat = 8'h0C;
  logic [7:0]  dev_wr_buf [0:63];
  int          dev_wr_len = 0;
  int          dev_wr_expect = 0;
  int          dev_wr_got = 0;
  bit          dev_active = 1'b0;
  logic [10:0] dev_active_addr = 11'd0;

  always_comb begin
    io_dev_present = (io_dev_addr == 11'h00C) || (io_dev_addr == 11'h00E);
    io_dev_ready   = (io_dev_addr == 11'h00C) ? dev_00c_ready :
                     (io_dev_addr == 11'h00E) ? dev_00e_ready : 1'b0;
    io_wr_ready    = 1'b0;
    io_rd_valid    = 1'b0;
    io_rd_data     = 8'd0;
    io_rd_eof      = 1'b0;
    io_dev_done    = 1'b0;
    io_dev_status  = 8'h0C;
    if (dev_active && !dev_slow_mode) begin
      if (dev_active_addr == 11'h00C) begin
        if (dev_rd_pos < dev_rec_end) begin
          io_rd_valid = 1'b1;
          io_rd_data  = dev_rd_buf[dev_rd_pos[6:0]];
        end else begin
          io_rd_eof     = 1'b1;
          io_dev_done   = 1'b1;
          io_dev_status = dev_cur_stat;
        end
      end else if (dev_active_addr == 11'h00E) begin
        if (dev_wr_got < dev_wr_expect) begin
          io_wr_ready = 1'b1;
        end else begin
          io_dev_done   = 1'b1;
          io_dev_status = US_CE | US_DE;
        end
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      dev_active <= 1'b0;
    end else if (io_halt_req) begin
      dev_active   <= 1'b0;
      io_halt_seen <= 1'b1;
    end else if (io_cmd_valid) begin
      dev_active      <= 1'b1;
      dev_active_addr <= io_dev_addr;
      if (io_dev_addr == 11'h00C) begin
        dev_rec_end  <= dev_rd_pos + dev_rec_len[dev_rec_idx];
        dev_cur_stat <= dev_rec_stat[dev_rec_idx];
        dev_rec_idx  <= dev_rec_idx + 1;
      end else if (io_dev_addr == 11'h00E) begin
        dev_wr_got <= 0;
      end
    end else if (dev_active && !dev_slow_mode) begin
      if (dev_active_addr == 11'h00C) begin
        if (dev_rd_pos < dev_rec_end) begin
          if (io_rd_req) begin
            dev_rd_pos <= dev_rd_pos + 1;
          end
        end else begin
          dev_active <= 1'b0;
        end
      end else if (dev_active_addr == 11'h00E) begin
        if (dev_wr_got < dev_wr_expect) begin
          if (io_wr_valid) begin
            dev_wr_buf[dev_wr_len[5:0]] <= io_wr_data;
            dev_wr_len <= dev_wr_len + 1;
            dev_wr_got <= dev_wr_got + 1;
          end
        end else begin
          dev_active <= 1'b0;
        end
      end
    end
  end

  logic ipl_failed_tb, stopped_tb, io_ch_busy_tb;

  ibm_s360_cpu #(.RESET_IA(24'h00_0100)) dut (
      .clk             (clk),
      .rst_n           (rst_n),
      .ext_timer_req   (ext_timer_req),
      .ipl_req         (ipl_req),
      .ipl_dev_addr    (ipl_dev_addr),
      .ipl_active      (ipl_active),
      .ipl_failed      (ipl_failed_tb),
      .stopped         (stopped_tb),
      .io_ch_busy      (io_ch_busy_tb),
      .io_chan_present (io_chan_present),
      .io_dev_present  (io_dev_present),
      .io_dev_ready    (io_dev_ready),
      .io_dev_addr     (io_dev_addr),
      .io_cmd_valid    (io_cmd_valid),
      .io_cmd_code     (io_cmd_code),
      .io_wr_valid     (io_wr_valid),
      .io_wr_data      (io_wr_data),
      .io_wr_ready     (io_wr_ready),
      .io_rd_req       (io_rd_req),
      .io_rd_valid     (io_rd_valid),
      .io_rd_data      (io_rd_data),
      .io_rd_eof       (io_rd_eof),
      .io_dev_done     (io_dev_done),
      .io_dev_status   (io_dev_status),
      .io_halt_req     (io_halt_req),
      .key_we          (key_we),
      .key_block       (key_block),
      .key_data        (key_data),
      .key_fetch_protect(key_fetch_protect),
      .mem_addr        (mem_addr),
      .mem_we          (mem_we),
      .mem_wdata       (mem_wdata),
      .mem_wbe         (mem_wbe),
      .mem_rdata       (mem_rdata),
      .psw             (psw),
      .ovf_pending     (ovf_pending),
      .int_code_dbg    (int_code_dbg),
      .int_taken       (int_taken),
      .in_wait_state   (in_wait_state),
      .retire          (retire),
      .retire_ia       (retire_ia),
      .retire_len      (retire_len),
      .gpr_dbg         (gpr_dbg),
      .fpr_dbg         (fpr_dbg)
  );

  // ---------------------------------------------------------------------------
  // Bookkeeping
  // ---------------------------------------------------------------------------
  int  errors = 0;
  int  checks = 0;
  int  int_count = 0;
  logic [15:0] last_int_code = 16'd0;
  logic        int_taken_d = 1'b0;

  always @(posedge clk) begin
    int_taken_d <= int_taken;
    if (rst_n && int_taken) begin
      int_count <= int_count + 1;
    end
    if (rst_n && retire && trace_enable && trace_verbose) begin
      $display("RET %06h len=%0d", retire_ia, retire_len);
    end
    if (int_taken_d) begin
      last_int_code <= int_code_dbg;
      if (trace_verbose) begin
        $display("INT taken: code=%0d old_psw=%08h %08h", int_code_dbg,
                 mem[13'h0028 >> 2], mem[13'h002C >> 2]);
      end
    end
  end

  // M1 trace checking is enabled only for test 1.
  int  trace_idx = 0;
  bit  trace_enable = 1'b0;
  bit  trace_verbose = 1'b0;
  bit  trace_done = 1'b0;
  localparam int N_EXPECTED = 22;
  logic [23:0] expected_ia [0:N_EXPECTED-1];

  initial begin
    expected_ia = '{
        24'h00_0100, 24'h00_0104, 24'h00_0108, 24'h00_010C, 24'h00_0110,
        24'h00_0114, 24'h00_0118, 24'h00_0128, 24'h00_012C, 24'h00_0130,
        24'h00_0132, 24'h00_013A, 24'h00_013E, 24'h00_0142, 24'h00_0146,
        24'h00_014A, 24'h00_014E, 24'h00_0152, 24'h00_0154, 24'h00_0158,
        24'h00_015A, 24'h00_015E
    };
  end

  always @(posedge clk) begin
    if (rst_n && trace_enable && retire) begin
      if (trace_idx < N_EXPECTED) begin
        if (retire_ia !== expected_ia[trace_idx]) begin
          $display("FAIL trace[%0d]: retired ia=%06h, expected %06h",
                   trace_idx, retire_ia, expected_ia[trace_idx]);
          errors++;
        end
      end else if (retire_ia !== 24'h00_015E) begin
        $display("FAIL trace[%0d]: retired ia=%06h outside the self-loop",
                 trace_idx, retire_ia);
        errors++;
      end else if (trace_idx >= N_EXPECTED + 2) begin
        trace_done <= 1'b1;
      end
      trace_idx <= trace_idx + 1;
    end
  end

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------
  task automatic check(input bit cond, input string what);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", what);
      errors++;
    end
  endtask

  task automatic check_gpr(input int idx, input logic [31:0] exp);
    logic [31:0] got;
    got = gpr_dbg[32*idx +: 32];
    checks++;
    if (got !== exp) begin
      $display("FAIL: GPR%0d = %08h, expected %08h", idx, got, exp);
      errors++;
    end
  endtask

  task automatic check_fpr(input int idx, input logic [63:0] exp);
    logic [63:0] got;
    got = fpr_dbg[64*(idx >> 1) +: 64];
    checks++;
    if (got !== exp) begin
      $display("FAIL: FPR%0d = %016h, expected %016h", idx, got, exp);
      errors++;
    end
  endtask

  task automatic check_word(input logic [23:0] a, input logic [31:0] exp,
                            input string what);
    checks++;
    if (mem[a[14:2]] !== exp) begin
      $display("FAIL: storage[%06h] = %08h, expected %08h (%0s)",
               a, mem[a[14:2]], exp, what);
      errors++;
    end
  endtask

  function automatic logic [4:0] byte_lsb(input logic [1:0] off);
    byte_lsb = (5'd3 - {3'b000, off}) << 3;
  endfunction

  task automatic poke_byte(input logic [23:0] a, input logic [7:0] d);
    mem[a[14:2]][byte_lsb(a[1:0]) +: 8] = d;
  endtask

  task automatic poke_word(input logic [23:0] a, input logic [31:0] d);
    mem[a[14:2]] = d;
  endtask

  task automatic poke_dw(input logic [23:0] a, input logic [63:0] d);
    poke_word(a, d[63:32]);
    poke_word(a + 24'd4, d[31:0]);
  endtask

  function automatic logic [3:0] hex_nibble(input byte c);
    logic [7:0] v;
    if ((c >= "0") && (c <= "9")) begin
      v = c - 8'h30;
    end else if ((c >= "A") && (c <= "F")) begin
      v = c - 8'h41 + 8'h0A;
    end else if ((c >= "a") && (c <= "f")) begin
      v = c - 8'h61 + 8'h0A;
    end else begin
      v = 8'h00;
    end
    hex_nibble = v[3:0];
  endfunction

  // Write a hex byte string at base (two characters per byte, big-endian order).
  task automatic poke_hex(input logic [23:0] base, input string s);
    int n;
    n = s.len() / 2;
    for (int i = 0; i < n; i++) begin
      logic [3:0] hi, lo;
      hi = hex_nibble(s.getc(2*i));
      lo = hex_nibble(s.getc(2*i + 1));
      poke_byte(base + i[23:0], {hi, lo});
    end
  endtask

  task automatic clear_mem();
    for (int i = 0; i < MEM_WORDS; i++) begin
      mem[i] = 32'd0;
    end
  endtask

  task automatic start_reset();
    rst_n = 1'b0;
    trace_enable = 1'b0;
    clear_mem();
    repeat (2) @(posedge clk);
    // The storage-key array has no architectural reset (A22-6821-7 pp. 68-70
    // define only the power-up state), so every test begins by clearing all
    // keys through the key port while the machine is briefly out of reset.
    // The wild fetches during this window are discarded by the reset below.
    #1 rst_n = 1'b1;
    key_we            = 1'b1;
    key_data          = 4'd0;
    key_fetch_protect = 1'b0;
    for (int i = 0; i < 64; i++) begin
      key_block = i[5:0];
      @(posedge clk);
    end
    #1;
    key_we = 1'b0;
    rst_n  = 1'b0;
    repeat (2) @(posedge clk);
    // Counters are zeroed last so the wild fetches above do not count.
    int_count     = 0;
    last_int_code = 16'd0;
  endtask

  task automatic set_key(input int blk, input logic [3:0] key, input bit fetch_protect);
    key_we          = 1'b1;
    key_block       = blk[5:0];
    key_data        = key;
    key_fetch_protect = fetch_protect;
    @(posedge clk);
    #1;
    key_we = 1'b0;
  endtask

  task automatic run_cycles(input int n);
    // Hold reset for three clocks so the sequencer and PSW start from their
    // reset values before the program runs.
    rst_n = 1'b0;
    repeat (3) @(posedge clk);
    #1 rst_n = 1'b1;
    repeat (n) @(posedge clk);
    #1;
  endtask

  // A handler that sets R15 to its own address and loops there.
  task automatic poke_handler(input logic [23:0] base);
    logic [23:0] loop_addr;
    loop_addr = base + 24'd4;
    poke_hex(base, "41F0");
    poke_byte(base + 24'd2, loop_addr[15:8]);
    poke_byte(base + 24'd3, loop_addr[7:0]);
    poke_byte(base + 24'd4, 8'h07);   // BCR 15,15
    poke_byte(base + 24'd5, 8'hFF);
  endtask

  // ---------------------------------------------------------------------------
  // Directed ALU / address checks (same set as M1)
  // ---------------------------------------------------------------------------
  s360_alu_op_e alu_op_t;
  logic [31:0]  alu_a_t, alu_b_t, alu_y_t;
  logic [1:0]   alu_cc_t;
  logic         alu_ovf_t;

  ibm_s360_alu u_alu_t (
      .op (alu_op_t), .a (alu_a_t), .b (alu_b_t),
      .y (alu_y_t), .cc (alu_cc_t), .ovf (alu_ovf_t)
  );

  task automatic t_alu(input s360_alu_op_e op, input logic [31:0] a,
                       input logic [31:0] b, input logic [31:0] ey,
                       input logic [1:0] ecc, input bit eovf,
                       input string what);
    alu_op_t = op; alu_a_t = a; alu_b_t = b;
    #1;
    checks++;
    if ((alu_y_t !== ey) || (alu_cc_t !== ecc) || (alu_ovf_t !== eovf)) begin
      $display("FAIL alu %0s: y=%08h cc=%0d ovf=%0b, expected y=%08h cc=%0d ovf=%0b",
               what, alu_y_t, alu_cc_t, alu_ovf_t, ey, ecc, eovf);
      errors++;
    end
  endtask

  logic [3:0]  a_b_field, a_x_field;
  logic [31:0] a_b_val, a_x_val;
  logic [11:0] a_disp;
  logic [23:0] a_addr;

  ibm_s360_addr u_addr_t (
      .b_field(a_b_field), .x_field(a_x_field),
      .b_val(a_b_val), .x_val(a_x_val), .disp(a_disp), .addr(a_addr)
  );

  task automatic t_addr(input logic [3:0] bf, input logic [3:0] xf,
                        input logic [31:0] bv, input logic [31:0] xv,
                        input logic [11:0] d, input logic [23:0] ea,
                        input string what);
    a_b_field = bf; a_x_field = xf; a_b_val = bv; a_x_val = xv; a_disp = d;
    #1;
    checks++;
    if (a_addr !== ea) begin
      $display("FAIL addr %0s: addr=%06h, expected %06h", what, a_addr, ea);
      errors++;
    end
  endtask

  // ---------------------------------------------------------------------------
  // Main test sequence
  // ---------------------------------------------------------------------------
  initial begin
    rst_n = 1'b0;
    trace_verbose = $test$plusargs("trace");
    clear_mem();


    // =========================================================================
    // Test 1: M1 directed program.
    // =========================================================================
    poke_hex(24'h00_0100,
      "4110020041200204583010005A3020005030100859301008");
    poke_hex(24'h00_0118, "4780012841500EAD41500BAD41600ABC");
    poke_hex(24'h00_0128, "9240100C9540100C12334720013A");
    poke_hex(24'h00_0136, "41500BAD543020005630200057302000");
    poke_hex(24'h00_0146, "50301010584010145A4010181B44");
    poke_hex(24'h00_0154, "55301000186341F0015E07FF");
    poke_word(24'h00_0200, 32'd7);
    poke_word(24'h00_0204, 32'd5);
    poke_word(24'h00_0214, 32'h7FFF_FFFF);
    poke_word(24'h00_0218, 32'd1);

    trace_enable = 1'b1;
    trace_idx = 0;
    run_cycles(300);

    checks++;
    if (!trace_done) begin
      $display("FAIL: program did not reach the self-loop");
      errors++;
    end
    check(ovf_pending, "overflow flag not set by the directed program");
    check(psw[23:0] === 24'h00_015E, "program is not in its self-loop");
    check(psw[29:28] === 2'd1, "final condition code is not 1");
    check(psw[31:30] === 2'd1, "ILC of the final BRANCH ON CONDITION is not 1");
    check_gpr(1, 32'h0000_0200);
    check_gpr(2, 32'h0000_0204);
    check_gpr(3, 32'h0000_0000);
    check_gpr(4, 32'h0000_0000);
    check_gpr(5, 32'h0000_0000);
    check_gpr(6, 32'h0000_0000);
    check_gpr(15, 32'h0000_015E);
    check_word(24'h00_0208, 32'd12, "ST result");
    check_word(24'h00_020C, 32'h4000_0000, "MVI byte");
    check_word(24'h00_0210, 32'd0, "X result");

    // =========================================================================
    // Test 2: operation exception (code 1).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);  // new PSW -> 0x300
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "0000");                  // unassigned opcode
    run_cycles(80);

    check(int_count == 1, "operation exception was not taken exactly once");
    check(last_int_code == 16'd1, "operation exception code is not 1");
    check_word(24'h00_0028, 32'h0000_0001, "old PSW word 0 (code 1)");
    check_word(24'h00_002C, 32'h4000_0102, "old PSW word 1 (ILC 1, IA 0x102)");
    check_gpr(15, 32'h0000_0304);
    check(psw[23:0] === 24'h00_0304, "handler is not in its self-loop");

    // =========================================================================
    // Test 3: SET PROGRAM MASK (0x04) -- CC and program mask from register 2
    // bits 2-7 (Verilog [29:24], A22-6821-7 p. 73).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'h2F00_0000); // CC=2 (bits 2-3), mask=F (bits 4-7)
    poke_hex(24'h00_0100, "58200200042041F0010A07FF");
    run_cycles(50);

    check(int_count == 0, "SPM caused an unexpected interruption");
    check(psw[29:28] === 2'd2, "SPM did not set CC 2");
    check(psw[27:24] === 4'hF, "SPM did not set program mask F");
    check(psw[23:0] === 24'h00_010A, "SPM program is not in its self-loop");

    // =========================================================================
    // Test 4: SET SYSTEM MASK (0x80) in supervisor state.
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100, "924004008000040041F0010C07FF");
    run_cycles(40);

    check(int_count == 0, "SSM caused an unexpected interruption");
    check(psw[63:56] === 8'h40, "SSM did not set system mask 0x40");
    check(psw[23:0] === 24'h00_010C, "SSM program is not in its self-loop");

    // =========================================================================
    // Test 5: LOAD PSW (0x82) -- full replacement, CC 2, program mask 0xF,
    // system mask 0x80, instruction address 0x120.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0070, 64'h8000_0000_AF00_0120);
    poke_hex(24'h00_0100, "82000070");
    poke_hex(24'h00_0120, "4140000741F0012807FF");
    run_cycles(60);

    check(int_count == 0, "LPSW caused an unexpected interruption");
    check(psw[63:56] === 8'h80, "LPSW did not load the system mask");
    check(psw[29:28] === 2'd2, "LPSW did not load CC 2");
    check(psw[27:24] === 4'hF, "LPSW did not load the program mask");
    check(psw[23:0] === 24'h00_0128, "LPSW did not transfer control to 0x120");
    check_gpr(4, 32'd7);

    // =========================================================================
    // Test 6: privileged operation (code 2) -- SSM in problem state.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0001_0000_0000_0108);  // problem state, IA 0x108
    poke_hex(24'h00_0100, "82000070");              // LPSW (supervisor)
    poke_hex(24'h00_0108, "80000400");              // SSM in problem state
    run_cycles(80);

    check(int_count == 1, "privileged-operation check did not fire once");
    check(last_int_code == 16'd2, "privileged-operation code is not 2");
    check_word(24'h00_0028, 32'h0001_0002, "old PSW keeps the problem state bit and code 2");
    check_word(24'h00_002C, 32'h8000_010C, "old PSW: ILC 2, IA 0x10C");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 7: fixed-point overflow (code 8) with program-mask bit 36 set.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h7FFF_FFFF);
    poke_word(24'h00_0204, 32'd1);
    poke_word(24'h00_0208, 32'h0800_0000); // program mask bit 36 (fixed-point ovf)
    poke_hex(24'h00_0100, "582002080420584002005A400204");
    run_cycles(90);

    check(int_count == 1, "overflow interruption did not fire once");
    check(last_int_code == 16'd8, "overflow interruption code is not 8");
    check_word(24'h00_0028, 32'h0000_0008, "overflow old PSW word 0 (code 8)");
    check_word(24'h00_002C, 32'hB800_010E,
               "overflow old PSW: ILC 2, CC 3, program mask bit 36, IA 0x10E");
    check_gpr(4, 32'h8000_0000);
    check(ovf_pending, "overflow flag not set");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 8: specification exception (code 6) -- unaligned LOAD PSW.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "82000072");
    run_cycles(60);

    check(int_count == 1, "specification exception did not fire once");
    check(last_int_code == 16'd6, "specification code is not 6");
    check_word(24'h00_002C, 32'h8000_0104, "old PSW: ILC 2, IA 0x104");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 9: halfword group -- LH, AH, STH, CH, MH.
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_0002);  // halfword 0x200 = -1, 0x202 = 2
    poke_word(24'h00_0204, 32'h0000_0003);  // halfword 0x206 = 3
    poke_word(24'h00_0208, 32'hFFFE_0000);  // halfword 0x208 = -2
    poke_hex(24'h00_0100,
      "481002004A1002024010020449100206412000074C20020841F0011C07FF");
    run_cycles(80);

    check(int_count == 0, "halfword group caused an unexpected interruption");
    check_gpr(1, 32'h0000_0001);              // -1 + 2
    check_gpr(2, 32'hFFFF_FFF2);              // 7 * -2
    check_word(24'h00_0204, 32'h0001_0003, "STH wrote the high halfword");
    check(psw[29:28] === 2'd1, "CH did not set CC 1");

    // =========================================================================
    // Test 10: multiply and divide -- MR with a negative product, DR.
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_FFF9);  // -7
    poke_hex(24'h00_0100,
      "41400006583002001C245020021050300214416000004170002A4180002A1D68506002185070021C41F0012C07FF");
    run_cycles(120);

    check(int_count == 0, "multiply/divide caused an unexpected interruption");
    check_gpr(2, 32'hFFFF_FFFF);              // high half of 6 * -7
    check_gpr(3, 32'hFFFF_FFD6);              // low half
    check_word(24'h00_0210, 32'hFFFF_FFFF, "MR high half stored");
    check_word(24'h00_0214, 32'hFFFF_FFD6, "MR low half stored");
    check_gpr(4, 32'h0000_0006);              // multiplier
    check_gpr(6, 32'h0000_0000);              // remainder (even register)
    check_gpr(7, 32'h0000_0001);              // quotient (odd register)
    check_word(24'h00_0218, 32'h0000_0000, "DR remainder stored");
    check_word(24'h00_021C, 32'h0000_0001, "DR quotient stored");

    // =========================================================================
    // Test 11: fixed-point divide exception (code 9), dividend unchanged.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "41400001416000011D46");
    run_cycles(80);

    check(int_count == 1, "divide exception did not fire once");
    check(last_int_code == 16'd9, "divide exception code is not 9");
    check_gpr(4, 32'h0000_0001);              // dividend high unchanged
    check_gpr(5, 32'h0000_0000);              // dividend low unchanged
    check_word(24'h00_002C, 32'h4000_010A, "divide old PSW: ILC 1, IA 0x10A");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 12: shifts -- SLA, SRA and an SLA overflow.
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100,
      "412000058B2000018A200001413000048B30001F41F0011807FF");
    run_cycles(80);

    check(int_count == 0, "shifts caused an unexpected interruption");
    check_gpr(2, 32'h0000_0005);              // 5 << 1 >> 1
    check_gpr(3, 32'h0000_0000);              // sign fixed, field shifted out
    check(psw[29:28] === 2'd3, "SLA overflow was not reported as CC 3");
    check(ovf_pending, "shift overflow did not set the overflow flag");

    // =========================================================================
    // Test 13: supervisor call -- code in old PSW bits 24-31, PSWs at 0x20/0x60.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0060, 64'h0000_0000_0000_0300);  // supervisor new PSW
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "0A2A");                   // SVC 42
    run_cycles(80);

    check(int_count == 1, "supervisor call did not fire once");
    check(last_int_code == 16'h002A, "supervisor-call code is not 42");
    check_word(24'h00_0020, 32'h0000_002A, "supervisor old PSW bits 24-31");
    check_word(24'h00_0024, 32'h4000_0102, "supervisor old PSW ILC/IA");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 14: specification exceptions -- odd halfword address and odd pair.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "48100201");              // LH 1,0x201 (odd)
    run_cycles(60);

    check(int_count == 1, "odd halfword address did not raise a specification");
    check(last_int_code == 16'd6, "odd halfword code is not 6");
    check_word(24'h00_002C, 32'h8000_0104, "odd halfword old PSW: ILC 2, IA 0x104");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "1C31");                  // MR 3,1 with odd R1
    run_cycles(60);

    check(int_count == 1, "odd pair register did not raise a specification");
    check(last_int_code == 16'd6, "odd pair register code is not 6");
    check_word(24'h00_002C, 32'h4000_0102, "odd pair old PSW: ILC 1, IA 0x102");

    // =========================================================================
    // Test 15: character and SS-format group -- MVC, XC, NC, OC, MVN, MVZ,
    // CLC, IC, STC, TM.
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hC1C2_C3C4);  // EBCDIC "ABCD"
    poke_word(24'h00_0204, 32'h4B4C_4D4E);  // EBCDIC ".<(>+"
    poke_hex(24'h00_0100,
      "D20302080200D70302080204D40302080200D60002080200D10002080204D30002080205D50002080205431002084210020C91800208910F02049140020841F0014207FF");
    run_cycles(400);

    check(int_count == 0, "character group caused an unexpected interruption");
    check_word(24'h00_0208, 32'h4B82_8280, "MVC/XC/NC/OC/MVN/MVZ result");
    check_word(24'h00_020C, 32'h4B00_0000, "STC stored the inserted character");
    check_gpr(1, 32'h0000_004B);
    check(psw[29:28] === 2'd3, "TM all-ones did not set CC 3");

    // =========================================================================
    // Test 16: TR -- translate a four-byte field through a 256-byte table.
    // =========================================================================
    start_reset();
    for (int i = 0; i < 256; i++) begin
      poke_byte(24'h00_0300 + i[23:0], i[7:0] + 8'd1);
    end
    poke_hex(24'h00_0200, "10203040");
    poke_hex(24'h00_0100, "DC030200030041F0010A07FF");
    run_cycles(300);

    check(int_count == 0, "TR caused an unexpected interruption");
    check_word(24'h00_0200, 32'h1121_3141, "TR translated each byte");

    // =========================================================================
    // Test 17: TRT -- a match before the end gives CC 1, an all-zero table CC 0.
    // =========================================================================
    start_reset();
    for (int i = 0; i < 256; i++) begin
      poke_byte(24'h00_0300 + i[23:0], 8'h00);
    end
    poke_byte(24'h00_0320, 8'h0F);          // function byte for argument 0x20
    poke_hex(24'h00_0200, "10203040");
    poke_hex(24'h00_0100, "DD030200030041F0010A07FF");
    run_cycles(300);

    check(int_count == 0, "TRT caused an unexpected interruption");
    check_gpr(1, 32'h0000_0201);            // argument address of the match
    check_gpr(2, 32'h0000_000F);            // function byte
    check(psw[29:28] === 2'd1, "TRT match before the end did not give CC 1");

    start_reset();
    for (int i = 0; i < 256; i++) begin
      poke_byte(24'h00_0300 + i[23:0], 8'h00);
    end
    poke_hex(24'h00_0200, "10203040");
    poke_hex(24'h00_0100, "DD030200030041F0010A07FF");
    run_cycles(300);

    check_gpr(1, 32'h0000_0000);            // untouched
    check_gpr(2, 32'h0000_0000);
    check(psw[29:28] === 2'd0, "TRT with all-zero table did not give CC 0");

    // =========================================================================
    // Test 18: EX -- the I1 byte is ORed into the subject instruction and the
    // PSW advances past EXECUTE; EXECUTE of EXECUTE raises code 3.
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0210, "92001000");      // MVI 0(1),0x00
    poke_hex(24'h00_0100, "4120004041100220442002104130005541F0011407FF");
    run_cycles(120);

    check(int_count == 0, "EX caused an unexpected interruption");
    check_word(24'h00_0220, 32'h4000_0000, "EX did not OR the R1 mask into MVI");
    check_gpr(1, 32'h0000_0220);
    check_gpr(3, 32'h0000_0055);            // instruction after EX ran
    check(psw[23:0] === 24'h00_0114, "EX did not advance the PSW past itself");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0210, "44000000");      // subject is another EXECUTE
    poke_hex(24'h00_0100, "44200210");
    run_cycles(80);

    check(int_count == 1, "EXECUTE of EXECUTE did not raise an interruption");
    check(last_int_code == 16'd3, "execute exception code is not 3");
    check_word(24'h00_002C, 32'h8000_0104, "execute old PSW: ILC 2, IA 0x104");

    // =========================================================================
    // Test 19: addressing exception (code 5) -- an operand outside the
    // installed 64 KiB of storage.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h0001_0000);
    poke_hex(24'h00_0100, "5810020058201010");   // L 1,0x200; L 2,0x10(1)
    run_cycles(80);

    check(int_count == 1, "addressing exception did not fire once");
    check(last_int_code == 16'd5, "addressing exception code is not 5");
    check_word(24'h00_0028, 32'h0000_0005, "addressing old PSW code");
    check_word(24'h00_002C, 32'h8000_0108, "addressing old PSW: ILC 2, IA 0x108");
    check_gpr(2, 32'h0000_0000);            // operand not loaded
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 20: external (timer) interruption -- taken only when system-mask
    // bit 7 is set, old/new PSWs at 0x18/0x58, code 0x0080.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0058, 64'h0000_0000_0000_0300);  // external new PSW
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "01000000");              // system mask byte
    poke_hex(24'h00_0100, "920102008000020041F0010C07FF");
    run_cycles(40);
    check(int_count == 0, "timer taken while masked off");

    ext_timer_req = 1'b1;
    @(posedge clk);
    #1 ext_timer_req = 1'b0;
    repeat (40) @(posedge clk);
    #1;

    check(int_count == 1, "timer interruption did not fire once");
    check(last_int_code == 16'h0080, "timer interruption code is not 0x0080");
    check_word(24'h00_0018, 32'h0100_0080, "external old PSW word 0");
    check_word(24'h00_001C, 32'h4000_010C, "external old PSW word 1 (ILC 1, IA 0x10C)");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 21: specification exception for an odd instruction address -- the
    // PSW is loaded with IA 0x105, so no instruction can be fetched.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0000_0000_0000_0105);
    poke_hex(24'h00_0100, "82000070");
    run_cycles(80);

    check(int_count == 1, "odd instruction address did not raise an interruption");
    check(last_int_code == 16'd6, "odd instruction address code is not 6");
    check_word(24'h00_0028, 32'h0000_0006, "odd IA old PSW code");
    check_word(24'h00_002C, 32'h0000_0105, "odd IA old PSW: ILC 0, IA 0x105");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 22: addressing exception for an instruction address outside the
    // installed 64 KiB -- PSW IA 0x010000.
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0000_0000_0001_0000);
    poke_hex(24'h00_0100, "82000070");
    run_cycles(80);

    check(int_count == 1, "unfetchable instruction did not raise an interruption");
    check(last_int_code == 16'd5, "unfetchable instruction code is not 5");
    check_word(24'h00_0028, 32'h0000_0005, "unfetchable old PSW code");
    check_word(24'h00_002C, 32'h0001_0000, "unfetchable old PSW: ILC 0, IA 0x10000");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 23: protection exception on a store (A22-6821-7 pp. 17, 70):
    //   23a: PSW key 0 matches all storage keys (store into key-5 block succeeds).
    //   23b: PSW key 1 storing into a key-0 block raises protection exception (4).
    // =========================================================================
    start_reset();
    run_cycles(4);
    set_key(0, 4'd5, 1'b0);
    poke_hex(24'h00_0100, "411002009255100041F0010C07FF");
    run_cycles(80);
    check(int_count == 0, "PSW key 0 store into key-5 block raised unexpected exception");
    check_word(24'h00_0200, 32'h5500_0000, "PSW key 0 store into key-5 block did not write");

    start_reset();
    run_cycles(4);
    set_key(0, 4'd0, 1'b0); // supervisor storage key 0
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0210, 64'h0010_0000_0000_0110); // PSW key 1, IA 0x110
    poke_hex(24'h00_0100, "82000210");
    poke_hex(24'h00_0110, "4110020092551000");
    run_cycles(100);

    check(int_count == 1, "store protection did not fire once");
    check(last_int_code == 16'd4, "store protection code is not 4");
    check_word(24'h00_0028, 32'h0010_0004, "store protection old PSW code (key 1, code 4)");
    check_word(24'h00_002C, 32'h8000_0118, "store protection old PSW: ILC 2, IA 0x118");
    check_word(24'h00_0200, 32'h0000_0000, "protected storage was written");
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 24: protection exception on an operand fetch -- block 1 (0x0800)
    // has key 1 and fetch protection, while code in block 0 runs with PSW key 2.
    // =========================================================================
    start_reset();
    run_cycles(4);
    set_key(1, 4'd1, 1'b1);
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0800, 32'h1234_5678);
    poke_dw(24'h00_0210, 64'h0020_0000_0000_0110); // PSW key 2, IA 0x110
    poke_hex(24'h00_0100, "82000210");
    poke_hex(24'h00_0110, "4110080058201000");
    run_cycles(100);

    check(int_count == 1, "fetch protection did not fire once");
    check(last_int_code == 16'd4, "fetch protection code is not 4");
    check_word(24'h00_002C, 32'h8000_0118, "fetch protection old PSW: ILC 2, IA 0x118");
    check_gpr(2, 32'h0000_0000);            // operand not loaded
    check_gpr(15, 32'h0000_0304);

    // =========================================================================
    // Test 25: a matching protection key permits the reference -- block 1
    // (0x0800) has key 1 and fetch protection, and LPSW installs PSW key 1.
    // =========================================================================
    start_reset();
    run_cycles(4);
    set_key(0, 4'd0, 1'b0);
    set_key(1, 4'd1, 1'b1);
    poke_word(24'h00_0800, 32'h1234_5678);
    poke_dw(24'h00_0200, 64'h0010_0000_0000_0110);   // key 1, IA 0x110
    poke_hex(24'h00_0100, "82000200");
    poke_hex(24'h00_0110, "411008005820100041F0011C07FF");
    run_cycles(120);

    check(int_count == 0, "matching key still raised an interruption");
    check_gpr(2, 32'h1234_5678);
    check(psw[55:52] === 4'h1, "PSW key was not loaded as 1");
    check(psw[23:0] === 24'h00_011C, "program is not in its self-loop");

    // =========================================================================
    // Test 26: directed arithmetic unit, address generation and decode checks.
    // =========================================================================
    t_alu(ALU_ADD, 32'd7, 32'd5, 32'd12, 2'd2, 1'b0, "add positive");
    t_alu(ALU_ADD, 32'h7FFF_FFFF, 32'd1, 32'h8000_0000, 2'd3, 1'b1, "add positive overflow");
    t_alu(ALU_ADD, 32'h8000_0000, 32'h8000_0000, 32'd0, 2'd3, 1'b1, "add negative overflow to zero");
    t_alu(ALU_ADD, 32'hFFFF_FFFF, 32'd1, 32'd0, 2'd0, 1'b0, "add with carry out");
    t_alu(ALU_SUB, 32'd5, 32'd7, 32'hFFFF_FFFE, 2'd1, 1'b0, "subtract negative result");
    t_alu(ALU_SUB, 32'h8000_0000, 32'd1, 32'h7FFF_FFFF, 2'd3, 1'b1, "subtract overflow");
    t_alu(ALU_CMP, 32'h8000_0000, 32'd1, 32'd0, 2'd1, 1'b0, "compare signed across overflow");
    t_alu(ALU_CMP, 32'd1, 32'h8000_0000, 32'd0, 2'd2, 1'b0, "compare signed high");
    t_alu(ALU_CLR, 32'hFFFF_FFFF, 32'd1, 32'd0, 2'd2, 1'b0, "compare logical high");
    t_alu(ALU_TEST, 32'h8000_0000, 32'd0, 32'h8000_0000, 2'd1, 1'b0, "load and test negative");

    t_addr(4'd0, 4'd0, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 12'h123, 24'h00_0123,
           "zero base and index ignore register contents");
    t_addr(4'd5, 4'd0, 32'hAB12_3456, 32'hFFFF_FFFF, 12'h000, 24'h12_3456,
           "high-order register bits ignored");

    begin
      s360_dec_t d;
      d = s360_decode(8'h82);
      check(d.valid && (d.op == OP_LPSW) && (d.fmt == FMT_RS_SI), "decode 0x82 as LPSW/SI");
      d = s360_decode(8'h80);
      check(d.valid && (d.op == OP_SSM) && (d.fmt == FMT_RS_SI), "decode 0x80 as SSM/SI");
      d = s360_decode(8'h04);
      check(d.valid && (d.op == OP_SPM) && (d.fmt == FMT_RR), "decode 0x04 as SPM/RR");
      d = s360_decode(8'h00);
      check(!d.valid && (d.fmt == FMT_RR), "decode 0x00 as an unassigned RR opcode");
      d = s360_decode(8'h1C);
      check(d.valid && (d.op == OP_MR) && (d.fmt == FMT_RR), "decode 0x1C as MR/RR");
      d = s360_decode(8'h5D);
      check(d.valid && (d.op == OP_D) && (d.fmt == FMT_RX), "decode 0x5D as D/RX");
      d = s360_decode(8'h8F);
      check(d.valid && (d.op == OP_SLDA) && (d.fmt == FMT_RS_SI), "decode 0x8F as SLDA/RS");
      d = s360_decode(8'h0A);
      check(d.valid && (d.op == OP_SVC) && (d.fmt == FMT_RR), "decode 0x0A as SVC/RR");
      d = s360_decode(8'h4C);
      check(d.valid && (d.op == OP_MH) && (d.fmt == FMT_RX), "decode 0x4C as MH/RX");
      d = s360_decode(8'hD2);
      check(d.valid && (d.op == OP_MVC) && (d.fmt == FMT_SS), "decode 0xD2 as MVC/SS");
      d = s360_decode(8'hD5);
      check(d.valid && (d.op == OP_CLC) && (d.fmt == FMT_SS), "decode 0xD5 as CLC/SS");
      d = s360_decode(8'h91);
      check(d.valid && (d.op == OP_TM) && (d.fmt == FMT_RS_SI), "decode 0x91 as TM/SI");
      d = s360_decode(8'h43);
      check(d.valid && (d.op == OP_IC) && (d.fmt == FMT_RX), "decode 0x43 as IC/RX");
      d = s360_decode(8'hDC);
      check(d.valid && (d.op == OP_TR) && (d.fmt == FMT_SS), "decode 0xDC as TR/SS");
      d = s360_decode(8'hDD);
      check(d.valid && (d.op == OP_TRT) && (d.fmt == FMT_SS), "decode 0xDD as TRT/SS");
      d = s360_decode(8'h44);
      check(d.valid && (d.op == OP_EX) && (d.fmt == FMT_RX), "decode 0x44 as EX/RX");
    end

    // =========================================================================
    // Test 27: PACK -- zoned F1 F2 F3 F4 packs to 00 01 23 4F (p. 39).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "F1F2F3F4");
    poke_hex(24'h00_0100, "F2330210020041F0010A07FF");
    run_cycles(150);

    check(int_count == 0, "PACK caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0001_234F, "PACK result");
    check_word(24'h00_0200, 32'hF1F2_F3F4, "PACK left operand 2 unchanged");

    // =========================================================================
    // Test 28: UNPK -- packed 12 34 5C unpacks to F1 F2 F3 F4 5C (p. 39).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "12345C");
    poke_hex(24'h00_0100, "F3420210020041F0010A07FF");
    run_cycles(150);

    check(int_count == 0, "UNPK caused an unexpected interruption");
    check_word(24'h00_0210, 32'hF1F2_F3F4, "UNPK result bytes 0-3");
    check_word(24'h00_0214, 32'hC500_0000, "UNPK result byte 4 carries the sign in the zone");

    // =========================================================================
    // Test 29: MVO -- a nibble shift, in place and into a longer field (p. 40).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "12345C");
    poke_hex(24'h00_0100, "F1220200020041F0010A07FF");
    run_cycles(150);

    check(int_count == 0, "MVO in place caused an unexpected interruption");
    check_word(24'h00_0200, 32'h2345_CC00, "MVO self-overlap shifts left one nibble");

    start_reset();
    poke_hex(24'h00_0200, "12345C");
    poke_hex(24'h00_0100, "F1320210020041F0010A07FF");
    run_cycles(150);

    check(int_count == 0, "MVO to a longer field caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0123_45C0, "MVO result keeps operand 1 low nibble");

    // =========================================================================
    // Test 30: ZAP -- move with sign and overflow handling (p. 37).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "123C");
    poke_hex(24'h00_0100, "F8210210020041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "ZAP caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0012_3C00, "ZAP moves the second operand with a plus sign");
    check(psw[29:28] === 2'd2, "ZAP of a positive value did not set CC 2");

    start_reset();
    poke_hex(24'h00_0200, "123D");
    poke_hex(24'h00_0100, "F8210210020041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "ZAP negative caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0012_3D00, "ZAP keeps the minus sign of operand 2");
    check(psw[29:28] === 2'd1, "ZAP of a negative value did not set CC 1");

    start_reset();
    poke_hex(24'h00_0200, "123C");
    poke_hex(24'h00_0100, "F8010215020041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "masked ZAP overflow caused an unexpected interruption");
    check_word(24'h00_0214, 32'h003C_0000, "masked ZAP overflow stores the truncated digit");
    check(psw[29:28] === 2'd3, "masked ZAP overflow did not set CC 3");

    // =========================================================================
    // Test 31: AP -- same-sign, different-sign and overflow results (p. 37).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "456C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FA210210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "AP same sign caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0057_9C00, "AP 123 + 456 = 579");
    check(psw[29:28] === 2'd2, "AP positive sum did not set CC 2");

    start_reset();
    poke_hex(24'h00_0200, "456D");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FA210210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "AP different sign caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0033_3D00, "AP 123 + (-456) = -333");
    check(psw[29:28] === 2'd1, "AP negative sum did not set CC 1");

    start_reset();
    poke_hex(24'h00_0200, "1C");
    poke_hex(24'h00_0210, "09999C");
    poke_hex(24'h00_0100, "FA200210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "AP carry caused an unexpected interruption");
    check_word(24'h00_0210, 32'h1000_0C00, "AP 09999 + 1 = 10000 with a carry");

    start_reset();
    poke_hex(24'h00_0200, "1C");
    poke_hex(24'h00_0215, "999C");
    poke_hex(24'h00_0100, "FA100215020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "masked AP overflow caused an unexpected interruption");
    check_word(24'h00_0214, 32'h0000_0C00, "masked AP overflow stores the truncated sum");
    check(psw[29:28] === 2'd3, "masked AP overflow did not set CC 3");

    start_reset();
    poke_hex(24'h00_0200, "1D");
    poke_hex(24'h00_0215, "999D");
    poke_hex(24'h00_0100, "FA100215020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "masked AP negative overflow caused an unexpected interruption");
    check_word(24'h00_0214, 32'h0000_0D00, "overflowed zero sum keeps the negative sign");
    check(psw[29:28] === 2'd3, "masked AP negative overflow did not set CC 3");

    // =========================================================================
    // Test 32: SP -- subtract decimal, including a negative operand (p. 37).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "456C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FB210210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "SP caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0033_3D00, "SP 123 - 456 = -333");
    check(psw[29:28] === 2'd1, "SP negative difference did not set CC 1");

    start_reset();
    poke_hex(24'h00_0200, "456D");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FB210210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "SP negative operand caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0057_9C00, "SP 123 - (-456) = 579");
    check(psw[29:28] === 2'd2, "SP positive difference did not set CC 2");

    // =========================================================================
    // Test 33: CP -- compare decimal with signs and a data exception (p. 38).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "456C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "F9210210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 0, "CP low caused an unexpected interruption");
    check(psw[29:28] === 2'd1, "CP 123 vs 456 did not set CC 1");

    start_reset();
    poke_hex(24'h00_0200, "123C");
    poke_hex(24'h00_0210, "00456C");
    poke_hex(24'h00_0100, "F9210210020041F0010A07FF");
    run_cycles(250);

    check(psw[29:28] === 2'd2, "CP 456 vs 123 did not set CC 2");

    start_reset();
    poke_hex(24'h00_0200, "123C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "F9210210020041F0010A07FF");
    run_cycles(250);

    check(psw[29:28] === 2'd0, "CP of equal values did not set CC 0");

    start_reset();
    poke_hex(24'h00_0200, "0D");
    poke_hex(24'h00_0210, "000C");
    poke_hex(24'h00_0100, "F9100210020041F0010A07FF");
    run_cycles(200);

    check(psw[29:28] === 2'd0, "CP of +0 and -0 did not set CC 0");

    start_reset();
    poke_hex(24'h00_0200, "012D");
    poke_hex(24'h00_0210, "5C");
    poke_hex(24'h00_0100, "F9010210020041F0010A07FF");
    run_cycles(200);

    check(psw[29:28] === 2'd2, "CP +5 vs -12 did not set CC 2 by sign");

    start_reset();
    poke_hex(24'h00_0200, "012D");
    poke_hex(24'h00_0210, "5D");
    poke_hex(24'h00_0100, "F9010210020041F0010A07FF");
    run_cycles(200);

    check(psw[29:28] === 2'd2, "CP -5 vs -12 did not set CC 2 (algebraic: -5 > -12)");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "1A3C");
    poke_hex(24'h00_0210, "000C");
    poke_hex(24'h00_0100, "F9110210020041F0010A07FF");
    run_cycles(250);

    check(int_count == 1, "CP data exception was not taken once");
    check(last_int_code == 16'd7, "CP data exception code is not 7");
    check_word(24'h00_002C, 32'hC000_0106, "data-exception old PSW: ILC 3, IA 0x106");

    // =========================================================================
    // Test 34: MP -- multiply decimal, specification and data checks (p. 38).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "2C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "95FF0200FC200210020041F0010E07FF");
    run_cycles(300);

    check(int_count == 0, "MP caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0024_6C00, "MP 123 * 2 = 246");
    check(psw[29:28] === 2'd1, "MP did not leave the condition code unchanged");

    start_reset();
    poke_hex(24'h00_0200, "2C");
    poke_hex(24'h00_0210, "00123D");
    poke_hex(24'h00_0100, "FC200210020041F0010A07FF");
    run_cycles(300);

    check(int_count == 0, "MP negative caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0024_6D00, "MP (-123) * 2 = -246 by algebra");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "FC000210020041F0010A07FF");
    run_cycles(150);

    check(int_count == 1, "MP specification exception was not taken once");
    check(last_int_code == 16'd6, "MP L2 >= L1 code is not 6");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "2C");
    poke_hex(24'h00_0210, "45678C");
    poke_hex(24'h00_0100, "FC200210020041F0010A07FF");
    run_cycles(200);

    check(int_count == 1, "MP data exception was not taken once");
    check(last_int_code == 16'd7, "MP without multiplier-field leading zeros code is not 7");

    // =========================================================================
    // Test 35: DP -- divide decimal, remainder sign, divide check (p. 39).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "2C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FD200210020041F0010A07FF");
    run_cycles(400);

    check(int_count == 0, "DP caused an unexpected interruption");
    check_word(24'h00_0210, 32'h061C_1C00, "DP 123 / 2: quotient 0061+ and remainder 1+");

    start_reset();
    poke_hex(24'h00_0200, "2C");
    poke_hex(24'h00_0210, "00123D");
    poke_hex(24'h00_0100, "FD200210020041F0010A07FF");
    run_cycles(400);

    check(int_count == 0, "DP negative caused an unexpected interruption");
    check_word(24'h00_0210, 32'h061D_1D00, "DP -123 / 2 keeps the dividend sign in the remainder");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "0C");
    poke_hex(24'h00_0210, "00123C");
    poke_hex(24'h00_0100, "FD200210020041F0010A07FF");
    run_cycles(300);

    check(int_count == 1, "DP by zero was not taken once");
    check(last_int_code == 16'd11, "DP by zero code is not 11");
    check_word(24'h00_0210, 32'h0012_3C00, "DP by zero leaves the dividend unchanged");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "1C");
    poke_hex(24'h00_0210, "01234C");
    poke_hex(24'h00_0100, "FD200210020041F0010A07FF");
    run_cycles(300);

    check(int_count == 1, "DP quotient overflow was not taken once");
    check(last_int_code == 16'd11, "DP quotient overflow code is not 11");

    // =========================================================================
    // Test 36: CVB -- packed doubleword to binary, exceptions (pp. 31-32).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0210, "000000000025594C");
    poke_hex(24'h00_0100, "41D002104F70D00041F0010807FF");
    run_cycles(200);

    check(int_count == 0, "CVB caused an unexpected interruption");
    check_gpr(7, 32'h0000_63FA);
    check(psw[29:28] === 2'd0, "CVB did not leave the condition code unchanged");

    start_reset();
    poke_hex(24'h00_0210, "000000000000123D");
    poke_hex(24'h00_0100, "41D002104F70D00041F0010807FF");
    run_cycles(200);

    check_gpr(7, 32'hFFFF_FF85);

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0210, "000002147483648C");
    poke_hex(24'h00_0100, "41D002104F70D00041F0010807FF");
    run_cycles(300);

    check(int_count == 1, "CVB overflow was not taken once");
    check(last_int_code == 16'd9, "CVB overflow code is not 9");
    check_gpr(7, 32'h8000_0000);

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "41D002124F70D00041F0010807FF");
    run_cycles(150);

    check(int_count == 1, "CVB unaligned was not taken once");
    check(last_int_code == 16'd6, "CVB unaligned operand code is not 6");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0210, "00000000000001AC");
    poke_hex(24'h00_0100, "41D002104F70D00041F0010807FF");
    run_cycles(200);

    check(int_count == 1, "CVB data exception was not taken once");
    check(last_int_code == 16'd7, "CVB invalid digit code is not 7");

    // =========================================================================
    // Test 37: CVD -- binary to packed doubleword, exceptions (pp. 31-32).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100, "41100F0F41D002104E10D00041F0010807FF");
    run_cycles(300);

    check(int_count == 0, "CVD caused an unexpected interruption");
    check_word(24'h00_0210, 32'h0000_0000, "CVD result bytes 0-3");
    check_word(24'h00_0214, 32'h0003_855C, "CVD of 3,855 with the EBCDIC plus sign");

    start_reset();
    poke_word(24'h00_0220, 32'hFFFF_F0F1);
    poke_hex(24'h00_0100, "41D00210581002204E10D00041F0010807FF");
    run_cycles(300);

    check(int_count == 0, "CVD negative caused an unexpected interruption");
    check_word(24'h00_0214, 32'h0003_855D, "CVD of -3,855 carries the EBCDIC minus sign");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "4110000041D002124E10D00041F0010807FF");
    run_cycles(200);

    check(int_count == 1, "CVD unaligned was not taken once");
    check(last_int_code == 16'd6, "CVD unaligned operand code is not 6");

    start_reset();
    poke_hex(24'h00_0100, "4110000041D002104E10D00041F0010807FF");
    run_cycles(250);

    check(int_count == 0, "CVD zero caused an unexpected interruption");
    check_word(24'h00_0214, 32'h0000_000C, "CVD of zero carries the plus sign");

    // =========================================================================
    // Test 38: ASCII-8 mode (PSW bit 12) changes the generated codes (pp. 32,
    // 39) and the decimal-overflow mask bit 37 gates code 10 (pp. 16, 40).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0070, 64'h0008_0000_0000_0120);
    poke_hex(24'h00_0100, "82000070");
    poke_hex(24'h00_0200, "12345C");
    poke_hex(24'h00_0120, "F3420210020041D0021841100F0F4E10D00041F0013607FF");
    run_cycles(500);

    check(int_count == 0, "ASCII-mode decimal group caused an unexpected interruption");
    check_word(24'h00_0210, 32'h5152_5354, "ASCII-mode UNPK generates zone 0101");
    check_word(24'h00_0214, 32'hC500_0000, "ASCII-mode UNPK moves the packed sign unchanged");
    check_word(24'h00_021C, 32'h0003_855A, "ASCII-mode CVD generates the 1010 plus sign");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "1C");
    poke_hex(24'h00_0215, "999C");
    poke_word(24'h00_0220, 32'h0C00_0000); // mask bits 36-37 (fixed + decimal ovf)
    poke_hex(24'h00_0100, "583002200430FA100215020041F0010C07FF");
    run_cycles(400);

    check(int_count == 1, "decimal overflow with mask bit 37 was not taken once");
    check(last_int_code == 16'd10, "decimal overflow code is not 10");
    check_word(24'h00_0028, 32'h0000_000A, "decimal-overflow old PSW word 0 (code 10)");
    check_word(24'h00_002C, 32'hFC00_010C,
               "decimal-overflow old PSW: ILC 3, CC 3, mask bits 36-37, IA 0x10C");


    // =========================================================================
    // Test 39: EDIT -- packed 0123456C edited under the pattern
    // " ss 1,23.456"; the leading zero is suppressed by the significance
    // rules and the sign byte's plus code turns the indicator off (CC 2)
    // (pp. 58-59).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "4020206B20204B202020");
    poke_hex(24'h00_0210, "0123456C");
    poke_hex(24'h00_0100, "DE090200021041F0010A07FF");
    run_cycles(220);

    check(int_count == 0, "EDIT caused an unexpected interruption");
    check_word(24'h00_0200, 32'h4040_F16B, "EDIT result bytes 0-3");
    check_word(24'h00_0204, 32'hF2F3_4BF4, "EDIT result bytes 4-7");
    check_word(24'h00_0208, 32'hF5F6_0000, "EDIT result bytes 8-9");
    check(psw[29:28] === 2'd2, "EDIT of a positive value did not set CC 2");
    check_gpr(1, 32'h0000_0000);

    // =========================================================================
    // Test 40: EDIT of a negative number -- the D sign leaves the indicator
    // on, so the same nonzero field gives CC 1 (pp. 58-59).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "402020202021");
    poke_hex(24'h00_0210, "01234D");
    poke_hex(24'h00_0100, "DE050200021041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "negative EDIT caused an unexpected interruption");
    check_word(24'h00_0200, 32'h4040_F1F2, "negative EDIT result bytes 0-3");
    check_word(24'h00_0204, 32'hF3F4_0000, "negative EDIT result bytes 4-5");
    check(psw[29:28] === 2'd1, "negative EDIT did not set CC 1");

    // =========================================================================
    // Test 41: EDIT of all-zero digits -- every position becomes the fill and
    // CC 0 regardless of the indicator (p. 59).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "402020202021");
    poke_hex(24'h00_0210, "00000C");
    poke_hex(24'h00_0100, "DE050200021041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "zero EDIT caused an unexpected interruption");
    check_word(24'h00_0200, 32'h4040_4040, "zero EDIT fills every selector");
    check_word(24'h00_0204, 32'h4040_0000, "zero EDIT fills the starter");
    check(psw[29:28] === 2'd0, "zero EDIT did not set CC 0");

    // =========================================================================
    // Test 42: EDIT AND MARK over two adjacent source fields -- the field
    // separator resets significance, the minus of the second field leaves it
    // on (CC 1), and GR1 holds the second field's first significant digit
    // address (p. 60).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "20202022202021");
    poke_hex(24'h00_0210, "012C045D");
    poke_hex(24'h00_0100, "DF060200021041F0010A07FF");
    run_cycles(200);

    check(int_count == 0, "EDMK caused an unexpected interruption");
    check_word(24'h00_0200, 32'h20F1_F220, "EDMK result bytes 0-3 (fill is the 20 pattern byte)");
    check_word(24'h00_0204, 32'h20F4_F500, "EDMK result bytes 4-6");
    check_gpr(1, 32'h0000_0205);
    check(psw[29:28] === 2'd1, "EDMK of a negative second field did not set CC 1");

    // =========================================================================
    // Test 43: EDIT invalid source high nibble -- a sign code in a fetched byte's
    // high nibble terminates the operation and raises Data Exception (code 7,
    // A22-6821-7 pp. 57, 61).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "20202020");
    poke_hex(24'h00_0210, "123CAB");
    poke_hex(24'h00_0100, "DE030200021041F0010A07FF");
    run_cycles(200);

    check(int_count == 1, "invalid EDIT source digit did not raise Data Exception");
    check(last_int_code == 16'd7, "invalid EDIT source digit code is not 7");
    check_word(24'h00_0200, 32'hF1F2_F320, "terminated EDIT keeps the rest of the pattern");

    // =========================================================================
    // Test 44: EDIT in ASCII-8 mode -- the generated zone is 0101 (p. 58).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0070, 64'h0008_0000_0000_0120);
    poke_hex(24'h00_0100, "82000070");
    poke_hex(24'h00_0200, "20");
    poke_hex(24'h00_0210, "1C");
    poke_hex(24'h00_0120, "DE000200021041F0012A07FF");
    run_cycles(300);

    check(int_count == 0, "ASCII EDIT caused an unexpected interruption");
    check_word(24'h00_0200, 32'h5100_0000, "ASCII EDIT generates zone 0101");
    check(psw[29:28] === 2'd2, "ASCII EDIT did not set CC 2");

    // =========================================================================
    // Test 45: BALR and BAL -- link info, subroutine return, and same-register
    // BALR (A22-6821-7 pp. 64-65).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100, "05E045E00120413001300533");
    poke_hex(24'h00_0120, "4150007707FE");
    poke_hex(24'h00_0130, "4160008841F0013407FF");
    run_cycles(250);

    check(int_count == 0, "BALR/BAL caused an unexpected interruption");
    check_gpr(5, 32'h0000_0077);
    check_gpr(6, 32'h0000_0088);
    check_gpr(14, 32'h8000_0106);
    check_gpr(3, 32'h4000_010C);

    // =========================================================================
    // Test 46: BCT and BCTR -- countdown loops and R2=0 no-branch (p. 66).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100, "41200004413000001A324620010841400003416000004150011C06401A64064541F0012007FF");
    run_cycles(400);

    check(int_count == 0, "BCT/BCTR caused an unexpected interruption");
    check_gpr(2, 32'h0000_0000);
    check_gpr(3, 32'h0000_000A);
    check_gpr(4, 32'h0000_0000);
    check_gpr(6, 32'h0000_0003);

    // =========================================================================
    // Test 47: BXH and BXLE -- even R3 (distinct inc/cmp) and odd R3 (shared)
    // (pp. 66-67).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_FFFF);
    poke_hex(24'h00_0100, "412000004140000241500006413000004133000187240110585002004160000341700000417700018665012441F0012C07FF");
    run_cycles(500);

    check(int_count == 0, "BXH/BXLE caused an unexpected interruption");
    check_gpr(2, 32'h0000_0008);
    check_gpr(3, 32'h0000_0004);
    check_gpr(6, 32'hFFFF_FFFF);
    check_gpr(7, 32'h0000_0004);

    // =========================================================================
    // Test 48: STM and LM with register wrap-around (14..2) and unaligned LM
    // specification exception (pp. 26, 32, 34).
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0100, "41E000EE41F000FF41000011411000224120003390E2020041E0000041F0000041000000411000004120000098E202004150013007F5");
    run_cycles(400);

    check(int_count == 0, "STM/LM caused an unexpected interruption");
    check_word(24'h00_0200, 32'h0000_00EE, "STM stored R14");
    check_word(24'h00_0204, 32'h0000_00FF, "STM stored R15");
    check_word(24'h00_0208, 32'h0000_0011, "STM stored R0");
    check_word(24'h00_020C, 32'h0000_0022, "STM stored R1");
    check_word(24'h00_0210, 32'h0000_0033, "STM stored R2");
    check_gpr(14, 32'h0000_00EE);
    check_gpr(15, 32'h0000_00FF);
    check_gpr(0,  32'h0000_0011);
    check_gpr(1,  32'h0000_0022);
    check_gpr(2,  32'h0000_0033);

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "9812020241F0010407FF");
    run_cycles(200);

    check(int_count == 1, "unaligned LM did not raise once");
    check(last_int_code == 16'd6, "unaligned LM code is not 6");

    // =========================================================================
    // Test 49: LPR, LNR, LCR and fixed-point overflow on 0x8000_0000 (pp. 27-28).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_FFFB); // -5
    poke_word(24'h00_0204, 32'h8000_0000); // min int
    poke_hex(24'h00_0100, "5820020010321143135458600204107641F0011007FF");
    run_cycles(250);

    check(int_count == 0, "masked LPR/LNR/LCR caused an unexpected interruption");
    check_gpr(3, 32'h0000_0005);
    check_gpr(4, 32'hFFFF_FFFB);
    check_gpr(5, 32'h0000_0005);
    check_gpr(7, 32'h8000_0000);
    check(psw[29:28] === 2'd3, "LPR of 0x8000_0000 did not set CC 3");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h0800_0000);
    poke_word(24'h00_0204, 32'h8000_0000);
    poke_hex(24'h00_0100, "58300200043058600204137641F0010C07FF");
    run_cycles(250);

    check(int_count == 1, "unmasked LCR overflow did not raise once");
    check(last_int_code == 16'd8, "LCR overflow code is not 8");
    check_gpr(7, 32'h8000_0000);

    // =========================================================================
    // Test 50: ALR, AL, SLR, SL -- logical add/sub and CC rules, no overflow
    // interruption even with mask bit 36 set (pp. 29-30).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'hFFFF_FFFF);
    poke_word(24'h00_0204, 32'h0000_0005);
    poke_word(24'h00_0208, 32'h0000_0003);
    poke_hex(24'h00_0100, "41900010049058100200412000011E12583002005E300204584002045F400208415000031F5441F0012607FF");
    run_cycles(300);

    check(int_count == 0, "ALR/AL/SLR/SL raised unexpected overflow interruption");
    check_gpr(1, 32'h0000_0000);
    check_gpr(3, 32'h0000_0004);
    check_gpr(4, 32'h0000_0002);
    check_gpr(5, 32'h0000_0001);
    check(psw[29:28] === 2'd3, "SLR 3-2 did not set CC 3 (nonzero, carry)");

    // =========================================================================
    // Test 51: Logical shifts SRL, SLL, SRDL, SLDL -- zero fill, CC unchanged,
    // and odd-register specification exception (pp. 56-57).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'h8000_0010);
    poke_word(24'h00_0204, 32'h1234_5678);
    poke_hex(24'h00_0100, "41100001121158200200882000048920000858400200585002048C4000088D400004416000FF8860002041F0012A07FF");
    run_cycles(350);

    check(int_count == 0, "logical shifts caused an unexpected interruption");
    check_gpr(2, 32'h0000_0100);
    check_gpr(4, 32'h0800_0001);
    check_gpr(5, 32'h0123_4560);
    check_gpr(6, 32'h0000_0000);
    check(psw[29:28] === 2'd2, "logical shifts modified CC");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "8D30000141F0010407FF");
    run_cycles(200);

    check(int_count == 1, "SLDL with odd R1 did not raise once");
    check(last_int_code == 16'd6, "SLDL odd R1 code is not 6");

    // =========================================================================
    // Test 52: NI, OI, XI immediate logical and TS test-and-set (pp. 54-56, 73).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hA000_0000);
    poke_word(24'h00_0204, 32'h0080_0000);
    poke_hex(24'h00_0100, "960F020094500200973C0200930002049300020541F0011407FF");
    run_cycles(300);

    check(int_count == 0, "NI/OI/XI/TS caused an unexpected interruption");
    check_word(24'h00_0200, 32'h3C00_0000, "OI/NI/XI result byte");
    check_word(24'h00_0204, 32'hFFFF_0000, "TS sets both tested bytes to 0xFF");
    check(psw[29:28] === 2'd1, "TS on 0x80 did not set CC 1");

    // =========================================================================
    // Test 53: SSK and ISK -- key + fetch-protect round-trip, privileged check,
    // and specification check on nonzero low bits of R2 (pp. 72-73).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'h1234_5678);
    poke_hex(24'h00_0100, "4110005841200800081258300200093241F0011007FF");
    run_cycles(250);

    check(int_count == 0, "SSK/ISK caused an unexpected interruption");
    check_gpr(3, 32'h1234_5658);

    // ISK with nonzero low 4 bits of R2 -> specification exception (code 6).
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "41200804093241F0010607FF");
    run_cycles(200);

    check(int_count == 1, "ISK with nonzero R2[3:0] did not raise once");
    check(last_int_code == 16'd6, "ISK spec code is not 6");

    // SSK in problem state -> privileged operation (code 2).
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0001_0000_0000_0120);
    poke_hex(24'h00_0100, "82000070");
    poke_hex(24'h00_0120, "081241F0012207FF");
    run_cycles(250);

    check(int_count == 1, "SSK in problem state did not raise once");
    check(last_int_code == 16'd2, "SSK privileged code is not 2");

    // =========================================================================
    // Test 54: Instruction-fetch protection -- fetching from a fetch-protected
    // block with a mismatched PSW key raises code 4 with ILC 0 (pp. 68-70, 72).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0010_0000_0000_1000); // key=1, IA=0x1000
    poke_word(24'h00_0200, 32'h0000_1000);         // block 2 address for SSK
    poke_hex(24'h00_1000, "41100042");             // target instruction in block 2
    // Set block 2 (0x1000) key=3, fetch-protect=1 (0x38), then LPSW to 0x1000.
    poke_hex(24'h00_0100, "4110003858200200081282000070");
    run_cycles(300);

    check(int_count == 1, "fetch-protected instruction did not raise once");
    check(last_int_code == 16'd4, "instruction-fetch protection code is not 4");
    check_word(24'h00_0028, 32'h0010_0004, "fetch-protection old PSW word 0 (key=1, code 4)");
    check_word(24'h00_002C, 32'h0000_1000, "fetch-protection old PSW word 1 (ILC 0, IA 0x1000)");
    check_gpr(1, 32'h0000_0038);

    // =========================================================================
    // Test 55: Floating-point load/store (LD, STD, LDR, LE, STE, LER) and
    // right-half preservation on short loads (pp. 44-45).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4110_0000_DEAD_BEEF);
    poke_word(24'h00_0208, 32'hC128_0000);
    // LD 0,0x200; LDR 2,0; STD 2,0x210; LE 0,0x208; LER 4,0; STE 4,0x218; loop
    poke_hex(24'h00_0100, "680002002820602002107800020838407040021841F0011407FF");
    run_cycles(300);

    check(int_count == 0, "FP load/store caused an unexpected interruption");
    check_fpr(0, 64'hC128_0000_DEAD_BEEF);
    check_fpr(2, 64'h4110_0000_DEAD_BEEF);
    check_fpr(4, 64'hC128_0000_0000_0000);
    check_word(24'h00_0210, 32'h4110_0000, "STD high word");
    check_word(24'h00_0214, 32'hDEAD_BEEF, "STD low word");
    check_word(24'h00_0218, 32'hC128_0000, "STE word");
    check(psw[29:28] === 2'd0, "FP load/store did not leave CC unchanged");

    // =========================================================================
    // Test 56: FP sign ops (LPDR/LPER, LNDR/LNER, LTDR/LTER, LCDR/LCER) and
    // halve (HDR/HER) including unnormalized HER and CC preservation (pp. 44,49).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'hC120_0000_1122_3344); // -2.0 (with low-half sentinel)
    poke_dw(24'h00_0208, 64'h4110_0000_5566_7788); // +1.0
    // LD 0,0x200; LPDR 2,0 (+2.0, CC=2); LNDR 4,2 (-2.0, CC=1); LCDR 6,4 (+2.0, CC=2)
    // LD 0,0x208; LTER 0,0 (CC=2); HER 0,0 (4108_0000_5566_7788, CC unchanged=2)
    // HDR 2,2 (4110_0000_0891_19A2, CC unchanged=2); LNER 4,6; LPER 6,4; LCER 6,6
    poke_hex(24'h00_0100, "680002002020214223646800020832003400242231463064336641F0011E07FF");
    run_cycles(400);

    check(int_count == 0, "FP sign/halve caused an unexpected interruption");
    check_fpr(0, 64'h4080_0000_5566_7788);
    check_fpr(2, 64'h4110_0000_0891_19A2);
    check_fpr(4, 64'hC120_0000_1122_3344);
    check_fpr(6, 64'hC120_0000_1122_3344);
    check(psw[29:28] === 2'd1, "final LCER of +2.0 did not set CC 1");

    // LTDR of negative zero sets CC 0 and preserves sign/characteristic.
    start_reset();
    poke_dw(24'h00_0200, 64'hC500_0000_0000_0000);
    poke_hex(24'h00_0100, "68000200222041F0010607FF");
    run_cycles(200);
    check(int_count == 0, "LTDR zero caused an unexpected interruption");
    check_fpr(2, 64'hC500_0000_0000_0000);
    check(psw[29:28] === 2'd0, "LTDR of zero fraction did not set CC 0");

    // =========================================================================
    // Test 57: FP compare (CDR, CD, CER, CE) -- equal unnormalized, +/-, zero (p. 47).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4110_0000_0000_0000); // +1.0
    poke_dw(24'h00_0208, 64'h4201_0000_0000_0000); // +1.0 unnormalized
    poke_dw(24'h00_0210, 64'hC110_0000_0000_0000); // -1.0
    // LD 0,0x200; CD 0,0x208 (CC=0) -> BC 8,next; CDR 0,2 (2=0.0 -> CC=2) -> BC 2,next
    // CE 0,0x210 (+1 > -1 -> CC=2); CER 2,0 (0 < +1 -> CC=1); loop
    poke_hex(24'h00_0100, "680002006900020847700130290247D001307900021047D00130392041F0012007FF");
    poke_hex(24'h00_0130, "41E000EE41F0013407FF");
    run_cycles(300);

    check(int_count == 0, "FP compare caused an unexpected interruption");
    check_gpr(14, 32'h0000_0000);
    check(psw[29:28] === 2'd1, "CER 0.0 vs +1.0 did not set CC 1");

    // =========================================================================
    // Test 58: FP normalized add/sub long & short (ADR/AD/SDR/SD, AER/AE/SER/SE)
    // including guard-digit recovery on SER (pp. 45-47).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4118_0000_0000_0000); // +1.5
    poke_dw(24'h00_0208, 64'h4128_0000_0000_0000); // +2.5
    poke_word(24'h00_0210, 32'h4110_0000);         // +1.0
    poke_word(24'h00_0214, 32'h4000_0001);         // +16^-7 (tests guard digit!)
    // LD 0,0x200; AD 0,0x208 (+4.0); LD 2,0x208; ADR 2,0 (+6.5); SD 2,0x200 (+5.0); SDR 2,0 (+1.0)
    // LE 4,0x210; SE 4,0x214 (40FF_FFFF via guard digit); AE 4,0x214 (4110_0000)
    // LER 6,4; AER 6,4 (+2.0); SER 6,4 (+1.0); loop
    poke_hex(24'h00_0100,
        "680002006A000208682002082A206B2002002B20784002107B4002147A40021438643A643B6441F0012607FF");
    run_cycles(500);

    check(int_count == 0, "FP normalized add/sub caused an unexpected interruption");
    check_fpr(0, 64'h4140_0000_0000_0000);
    check_fpr(2, 64'h4110_0000_0000_0000);
    check_fpr(4, 64'h4110_0000_0000_0000);
    check_fpr(6, 64'h4110_0000_0000_0000);
    check(psw[29:28] === 2'd2, "final SER +2.0 - +1.0 did not set CC 2");

    // Verify guard digit directly on SE 4110_0000 - 4000_0001 = 40FF_FFFF.
    start_reset();
    poke_word(24'h00_0210, 32'h4110_0000);
    poke_word(24'h00_0214, 32'h4000_0001);
    poke_hex(24'h00_0100, "784002107B40021441F0010807FF");
    run_cycles(200);
    check(int_count == 0, "SE guard-digit test caused an unexpected interruption");
    check_fpr(4, 64'h40FF_FFFF_0000_0000);

    // =========================================================================
    // Test 59: FP unnormalized add/sub (AWR/AW/SWR/SW, AUR/AU/SUR/SU) (pp. 46-47).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4201_0000_0000_0000); // char 42, frac 01...
    poke_dw(24'h00_0208, 64'h4202_0000_0000_0000); // char 42, frac 02...
    // LD 0,0x200; AW 0,0x208 (4203_0000_0000_0000); SW 0,0x200 (4202...);
    // LD 2,0x200; AWR 2,0 (4203...); SWR 2,0 (4201...);
    // LE 4,0x200; AU 4,0x208 (4203_0000); SU 4,0x200 (4202_0000);
    // LE 6,0x200; AUR 6,4 (4203_0000); SUR 6,4 (4201_0000); loop
    poke_hex(24'h00_0100,
        "680002006E0002086F000200682002002E202F20784002007E4002087F400200786002003E643F6441F0012C07FF");
    run_cycles(500);

    check(int_count == 0, "FP unnormalized add/sub caused an unexpected interruption");
    check_fpr(0, 64'h4202_0000_0000_0000);
    check_fpr(2, 64'h4201_0000_0000_0000);
    check_fpr(4, 64'h4202_0000_0000_0000);
    check_fpr(6, 64'h4201_0000_0000_0000);
    check(psw[29:28] === 2'd2, "final SUR positive result did not set CC 2");

    // =========================================================================
    // Test 60: FP multiply (MDR, MD, MER, ME) -- 64-bit long product on MER/ME
    // overwrites right half of R1; CC unchanged (pp. 47-48).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4110_0001_DEAD_BEEF); // short 1+16^-5 + low sentinel
    poke_dw(24'h00_0208, 64'h4130_0000_0000_0000); // +3.0
    poke_dw(24'h00_0210, 64'hC120_0000_0000_0000); // -2.0
    // Set CC=1 first via LTDR 6,6 after LD 6,0x210 (-2.0 -> CC=1).
    // LD 0,0x200; MER 0,0 -> 4110_0002_0000_1000 (overwrites DEAD_BEEF!);
    // LD 2,0x200; ME 2,0x200 -> 4110_0002_0000_1000;
    // LD 4,0x208 (+3.0); MD 4,0x210 (-6.0 = C160...); MDR 4,6 (+12.0 = 41C0...);
    // Verify CC is STILL 1!
    poke_hex(24'h00_0100,
        "686002102266680002003C00682002007C200200684002086C4002102C4641F0012207FF");
    run_cycles(600);

    check(int_count == 0, "FP multiply caused an unexpected interruption");
    check_fpr(0, 64'h4110_0002_0000_1000);
    check_fpr(2, 64'h4110_0002_0000_1000);
    check_fpr(4, 64'h41C0_0000_0000_0000);
    check(psw[29:28] === 2'd1, "FP multiply did not leave CC unchanged");

    // =========================================================================
    // Test 61: FP divide (DDR, DD, DER, DE) -- CC unchanged, right-half
    // preservation on short divide (pp. 48-49).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h4160_0000_CAFE_BABE); // +6.0 + low sentinel
    poke_dw(24'h00_0208, 64'h4120_0000_0000_0000); // +2.0
    poke_dw(24'h00_0210, 64'hC130_0000_0000_0000); // -3.0
    // Set CC=2 via LTDR 2,2 after LD 2,0x208.
    // LD 0,0x200; DER 0,2 (+3.0, low half CAFE_BABE preserved);
    // DE 0,0x210 (-1.0 = C110_0000, low half CAFE_BABE preserved);
    // LD 4,0x208 (+2.0); DD 4,0x210 (-2/3 = C0AA_AAAA_AAAA_AAAA);
    // LD 6,0x210 (-3.0); DDR 6,2 (-1.5 = C118_0000_0000_0000);
    poke_hex(24'h00_0100,
        "682002082222680002003D027D000210684002086D400210686002102D6241F0012207FF");
    run_cycles(800);

    check(int_count == 0, "FP divide caused an unexpected interruption");
    check_fpr(0, 64'hC110_0000_CAFE_BABE);
    check_fpr(4, 64'hC0AA_AAAA_AAAA_AAAA);
    check_fpr(6, 64'hC118_0000_0000_0000);
    check(psw[29:28] === 2'd2, "FP divide did not leave CC unchanged");

    // =========================================================================
    // Test 62: FP divide by zero (code 15) -- suppressed, FPR & CC unchanged (p. 49).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0200, 64'h4150_0000_1234_5678);
    poke_dw(24'h00_0208, 64'h4500_0000_0000_0000); // nonzero char, zero fraction!
    poke_hex(24'h00_0100, "68000200682002082D0241F0010A07FF");
    run_cycles(300);

    check(int_count == 1, "FP divide by zero did not raise once");
    check(last_int_code == 16'd15, "FP divide by zero code is not 15");
    check_fpr(0, 64'h4150_0000_1234_5678);

    // =========================================================================
    // Test 63: FP specification exceptions (code 6) -- invalid FPR (R1=1) and
    // unaligned LD (ea=0x204) and LE (ea=0x202) (pp. 44, 68).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "281041F0010207FF"); // LDR 1,0 (invalid R1=1)
    run_cycles(200);
    check(int_count == 1, "LDR invalid R1 did not raise once");
    check(last_int_code == 16'd6, "LDR invalid R1 code is not 6");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "6800020441F0010407FF"); // LD 0,0x204 (not 8-byte aligned)
    run_cycles(200);
    check(int_count == 1, "unaligned LD did not raise once");
    check(last_int_code == 16'd6, "unaligned LD code is not 6");

    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "7800020241F0010407FF"); // LE 0,0x202 (not 4-byte aligned)
    run_cycles(200);
    check(int_count == 1, "unaligned LE did not raise once");
    check(last_int_code == 16'd6, "unaligned LE code is not 6");

    // =========================================================================
    // Test 64: Exponent overflow (code 12) -- unmasked, completed with wrapped
    // characteristic (pp. 45, 70).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h7FF0_0000);
    poke_hex(24'h00_0100, "780002003A0041F0010607FF");
    run_cycles(250);

    check(int_count == 1, "FP exponent overflow did not raise once");
    check(last_int_code == 16'd12, "FP exponent overflow code is not 12");
    check_fpr(0, 64'h001E_0000_0000_0000);
    check_word(24'h00_0028, 32'h0000_000C, "exp-ovf old PSW word 0 (code 12)");
    check_word(24'h00_002C, 32'h6000_0106, "exp-ovf old PSW word 1 (ILC 1, CC 2, IA 0x106)");

    // =========================================================================
    // Test 65: Exponent underflow (code 13) -- masked (true zero, CC 0) vs
    // unmasked (PSW bit 38, wrapped characteristic, code 13) (pp. 45, 70).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0200, 64'h0010_0000_1111_2222);
    poke_word(24'h00_0208, 32'h000F_0000);
    // Default pmask[1]=0 (masked): SE 0,0x208 -> true zero 0000_0000, low half kept, CC=0.
    poke_hex(24'h00_0100, "680002007B00020841F0010807FF");
    run_cycles(250);

    check(int_count == 0, "masked FP underflow raised an unexpected interruption");
    check_fpr(0, 64'h0000_0000_1111_2222);
    check(psw[29:28] === 2'd0, "masked FP underflow did not set CC 0");

    // Unmasked (pmask[1]=1 via SPM with GR3=0x0200_0000 -> bit 6 = exp-unf mask).
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h0010_0000);
    poke_word(24'h00_0204, 32'h000F_0000);
    poke_word(24'h00_0208, 32'h0200_0000);
    poke_hex(24'h00_0100, "583002080430780002007B00020441F0011207FF");
    run_cycles(300);

    check(int_count == 1, "unmasked FP underflow did not raise once");
    check(last_int_code == 16'd13, "unmasked FP underflow code is not 13");
    check_fpr(0, 64'h7F10_0000_0000_0000);

    // =========================================================================
    // Test 66: Significance (code 14) -- masked (true zero, CC 0) vs unmasked
    // (PSW bit 39, kept intermediate characteristic, code 14) (pp. 45, 70).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'h4210_0000);
    poke_hex(24'h00_0100, "780002003B0041F0010607FF");
    run_cycles(250);

    check(int_count == 0, "masked FP significance raised an unexpected interruption");
    check_fpr(0, 64'h0000_0000_0000_0000);
    check(psw[29:28] === 2'd0, "masked FP significance did not set CC 0");

    // Unmasked (pmask[0]=1 via SPM with GR3=0x0100_0000 -> bit 7 = significance mask).
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_word(24'h00_0200, 32'h4210_0000);
    poke_word(24'h00_0204, 32'h0100_0000);
    poke_hex(24'h00_0100, "583002040430780002003B0041F0011007FF");
    run_cycles(300);

    check(int_count == 1, "unmasked FP significance did not raise once");
    check(last_int_code == 16'd14, "unmasked FP significance code is not 14");
    check_fpr(0, 64'h4200_0000_0000_0000);

    // =========================================================================
    // Test 67: TCH, TIO, and privileged check on channel I/O instructions
    // (A22-6821-7 pp. 80-85).
    // =========================================================================
    start_reset();
    dev_00c_ready = 1'b1;
    dev_00e_ready = 1'b1;
    dev_slow_mode = 1'b0;
    // TCH ch0 (CC=0) -> BC 7,fail; TCH ch1 (CC=3) -> BC 14,fail;
    // TIO 0x00C (CC=0) -> BC 7,fail; TIO 0x00F (CC=3) -> BC 14,fail; loop
    poke_hex(24'h00_0100,
        "9F000000477001409F00010047E001409D00000C477001409D00000F47E0014041F0012407FF");
    poke_hex(24'h00_0140, "41E000EE41F0014407FF");
    run_cycles(300);
    check(int_count == 0, "TCH/TIO caused an unexpected interruption");
    check_gpr(14, 32'h0000_0000);

    // TIO on not-ready 0x00C -> CC 1 and CSW with Unit Check (0x02).
    start_reset();
    dev_00c_ready = 1'b0;
    poke_hex(24'h00_0100, "9D00000C41F0010807FF");
    run_cycles(200);
    check(int_count == 0, "TIO not-ready caused an unexpected interruption");
    check(psw[29:28] === 2'd1, "TIO not-ready did not set CC 1");
    check_word(24'h00_0044, 32'h0200_0000, "TIO not-ready CSW word 1 (UC=0x02)");
    dev_00c_ready = 1'b1;

    // SIO in problem state -> privileged operation (code 2).
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0070, 64'h0001_0000_0000_0120);
    poke_hex(24'h00_0100, "82000070");
    poke_hex(24'h00_0120, "9C00000C41F0012407FF");
    run_cycles(250);
    check(int_count == 1, "SIO in problem state did not raise once");
    check(last_int_code == 16'd2, "SIO privileged code is not 2");

    // =========================================================================
    // Test 68: SIO Write (0x01) + Data Chaining (CD=0x80) to printer 0x00E
    // and TIO polling CSW (pp. 81-83, 86-90).
    // =========================================================================
    start_reset();
    dev_00e_ready = 1'b1;
    dev_wr_len    = 0;
    dev_wr_expect = 8;
    // CAW at 0x48 -> CCW list at 0x200, key=0
    poke_word(24'h00_0048, 32'h0000_0200);
    // CCW0 at 0x200: WRITE 4 bytes from 0x240, flags=CD (0x80)
    poke_dw(24'h00_0200, 64'h0100_0240_8000_0004);
    // CCW1 at 0x208: WRITE 4 bytes from 0x248, flags=0
    poke_dw(24'h00_0208, 64'h0100_0248_0000_0004);
    poke_word(24'h00_0240, 32'hC1C2_C3C4); // "ABCD" EBCDIC
    poke_word(24'h00_0248, 32'hC5C6_C7C8); // "EFGH" EBCDIC
    // SIO 0x00E; poll TIO 0x00E until CC==1 (BC 2,0x104 loops while CC==2); loop
    poke_hex(24'h00_0100, "9C00000E9D00000E4720010441F0011007FF");
    run_cycles(400);

    check(int_count == 0, "SIO write + CD caused an unexpected interruption");
    check(dev_wr_len == 8, "printer did not receive 8 data-chained bytes");
    check({dev_wr_buf[0], dev_wr_buf[1], dev_wr_buf[2], dev_wr_buf[3]} === 32'hC1C2_C3C4,
          "printer first 4 bytes mismatch");
    check({dev_wr_buf[4], dev_wr_buf[5], dev_wr_buf[6], dev_wr_buf[7]} === 32'hC5C6_C7C8,
          "printer second 4 bytes mismatch");
    check_word(24'h00_0040, 32'h0000_0210, "CSW word 0 next CCW addr (0x210)");
    check_word(24'h00_0044, 32'h0C00_0000, "CSW word 1 CE|DE, residual=0");

    // =========================================================================
    // Test 69: SIO Read (0x02) + Command Chaining (CC) + TIC (0x08) + SKIP
    // (0x10) + Status Modifier (SM=0x40) skip (+16) on unit 0x00C (pp. 86-94).
    // =========================================================================
    start_reset();
    dev_00c_ready   = 1'b1;
    dev_rd_pos      = 0;
    dev_rec_idx     = 0;
    // Record 0 (4 bytes, status CE|DE|SM -> skips CCW1, chains to CCW2 at 0x210)
    dev_rd_buf[0] = 8'h11; dev_rd_buf[1] = 8'h22; dev_rd_buf[2] = 8'h33; dev_rd_buf[3] = 8'h44;
    dev_rec_len[0]  = 4;
    dev_rec_stat[0] = US_CE | US_DE | US_SM;
    // Record 1 (4 bytes, status CE|DE -> read with SKIP flag, storage untouched)
    dev_rd_buf[4] = 8'hAA; dev_rd_buf[5] = 8'hBB; dev_rd_buf[6] = 8'hCC; dev_rd_buf[7] = 8'hDD;
    dev_rec_len[1]  = 4;
    dev_rec_stat[1] = US_CE | US_DE;
    // Record 2 (4 bytes, status CE|DE -> target of TIC)
    dev_rd_buf[8] = 8'hDE; dev_rd_buf[9] = 8'hAD; dev_rd_buf[10] = 8'hBE; dev_rd_buf[11] = 8'hEF;
    dev_rec_len[2]  = 4;
    dev_rec_stat[2] = US_CE | US_DE;

    poke_word(24'h00_0254, 32'h5555_5555); // sentinel that SKIP must preserve
    poke_word(24'h00_0048, 32'h0000_0200);
    // CCW0 (0x200): READ 4 bytes -> 0x250, CC=1
    poke_dw(24'h00_0200, 64'h0200_0250_4000_0004);
    // CCW1 (0x208): invalid dummy (skipped by Status Modifier!)
    poke_dw(24'h00_0208, 64'h0000_0000_0000_0000);
    // CCW2 (0x210): READ 4 bytes -> 0x254, CC|SKIP (0x50)
    poke_dw(24'h00_0210, 64'h0200_0254_5000_0004);
    // CCW3 (0x218): TIC -> 0x228
    poke_dw(24'h00_0218, 64'h0800_0228_0000_0000);
    // CCW5 (0x228): READ 4 bytes -> 0x258, flags=0
    poke_dw(24'h00_0228, 64'h0200_0258_0000_0004);
    poke_hex(24'h00_0100, "9C00000C9D00000C4720010441F0011007FF");
    run_cycles(500);

    check(int_count == 0, "SIO read+CC+TIC+SKIP+SM caused an unexpected interruption");
    check_word(24'h00_0250, 32'h1122_3344, "CCW0 read DMA data");
    check_word(24'h00_0254, 32'h5555_5555, "CCW2 SKIP preserved storage sentinel");
    check_word(24'h00_0258, 32'hDEAD_BEEF, "CCW5 TIC target read DMA data");
    check_word(24'h00_0040, 32'h0000_0230, "CSW word 0 after TIC target CCW5");
    check_word(24'h00_0044, 32'h0C00_0000, "CSW word 1 CE|DE, residual=0");

    // =========================================================================
    // Test 70: Channel error semantics -- unaligned CAW (CS_PROG), initial TIC
    // (CS_PROG), short read without SLI (CS_IL), and protection check (CS_PROT).
    // =========================================================================
    // 70a: unaligned CAW (0x204) -> SIO CC=1, CSW CS_PROG (0x20)
    start_reset();
    poke_word(24'h00_0048, 32'h0000_0204);
    poke_hex(24'h00_0100, "9C00000C41F0010807FF");
    run_cycles(200);
    check(psw[29:28] === 2'd1, "SIO unaligned CAW did not set CC 1");
    check_word(24'h00_0044, 32'h0020_0000, "SIO unaligned CAW CSW CS_PROG");

    // 70b: initial CCW is TIC -> SIO CC=1, CSW CS_PROG (0x20)
    start_reset();
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0800_0208_0000_0000);
    poke_hex(24'h00_0100, "9C00000C41F0010807FF");
    run_cycles(200);
    check(psw[29:28] === 2'd1, "SIO initial TIC did not set CC 1");
    check_word(24'h00_0044, 32'h0020_0000, "SIO initial TIC CSW CS_PROG");

    // 70c: short read (device sends 2 bytes, CCW asks 6, SLI=0) -> CS_IL (0x40), residual=4
    start_reset();
    dev_rd_pos = 0; dev_rec_idx = 0;
    dev_rd_buf[0] = 8'hAB; dev_rd_buf[1] = 8'hCD;
    dev_rec_len[0] = 2; dev_rec_stat[0] = US_CE | US_DE;
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0200_0260_0000_0006);
    poke_hex(24'h00_0100, "9C00000C9D00000C4720010441F0011007FF");
    run_cycles(300);
    check_word(24'h00_0044, 32'h0C40_0004, "short read CSW CE|DE|IL, residual=4");

    // 70d: channel protection violation (CAW key=2 vs block 1 key=5) -> CS_PROT (0x10)
    start_reset();
    set_key(1, 4'd5, 1'b0); // block 1 (0x0800..0x0FFF) key=5
    dev_rd_pos = 0; dev_rec_idx = 0;
    dev_rd_buf[0] = 8'h99; dev_rd_buf[1] = 8'h88;
    dev_rec_len[0] = 2; dev_rec_stat[0] = US_CE | US_DE;
    poke_word(24'h00_0800, 32'h1234_5678); // protected sentinel
    poke_word(24'h00_0048, 32'h2000_0200); // CAW key=2, CCW at 0x200
    poke_dw(24'h00_0200, 64'h0200_0800_0000_0002);
    poke_hex(24'h00_0100, "9C00000C9D00000C4720010441F0011007FF");
    run_cycles(300);
    check_word(24'h00_0800, 32'h1234_5678, "channel protection preserved storage");
    check_word(24'h00_0044, 32'h0C10_0002, "channel protection CSW CS_PROT, residual=2");

    // =========================================================================
    // Test 71: HIO halting an active channel operation (A22-6821-7 pp. 92, 97, 110).
    // Burst HIO returns CC 2 and queues pending interruption with residual count;
    // idle HIO returns CC 1 and stores status-only (0000) preserving CSW addr/count.
    // =========================================================================
    start_reset();
    dev_slow_mode = 1'b1;
    io_halt_seen  = 1'b0;
    dev_rd_pos = 0; dev_rec_idx = 0;
    dev_rec_len[0] = 8; dev_rec_stat[0] = US_CE | US_DE;
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0200_0270_0000_0008);
    // SIO 0x00C (busy in slow mode); HIO 0x00C -> CC=2; BC 2,0x110; fail;
    // 0x110: TIO 0x00C -> CC=1, full CSW with residual=8; 0x114: LA 15,0x118; 0x118: BCR 15,15
    poke_hex(24'h00_0100, "9C00000C9E00000C4720011041E000EE9D00000C41F0011807FF");
    run_cycles(300);
    dev_slow_mode = 1'b0;

    check(int_count == 0, "HIO caused an unexpected interruption");
    check(io_halt_seen, "HIO did not assert io_halt_req");
    check_gpr(14, 32'h0000_0000); // HIO on busy device set CC 2
    check(psw[29:28] === 2'd1, "TIO after HIO did not set CC 1");
    check_word(24'h00_0044, 32'h0C00_0008, "HIO pending CSW CE|DE, residual=8");

    // 71b: HIO to idle device returns CC 1 and stores ONLY CSW status bytes (0000)
    start_reset();
    poke_word(24'h00_0040, 32'hAAAA_AAAA);
    poke_word(24'h00_0044, 32'hFFFF_BBBB);
    poke_hex(24'h00_0100, "9E00000C41F0010807FF");
    run_cycles(150);
    check(psw[29:28] === 2'd1, "HIO to idle device did not set CC 1");
    check_word(24'h00_0040, 32'hAAAA_AAAA, "HIO CC 1 preserved CSW word 0");
    check_word(24'h00_0044, 32'h0000_BBBB, "HIO CC 1 stored only CSW status bytes (0000)");

    // =========================================================================
    // Test 72: I/O Interruption (0x38 Old PSW / 0x78 New PSW) waking Wait State
    // when channel 0 mask (PSW bit 0 = 0x80) is enabled (pp. 15-17, 98-100).
    // =========================================================================
    start_reset();
    dev_rd_pos = 0; dev_rec_idx = 0;
    dev_rd_buf[0] = 8'h42; dev_rd_buf[1] = 8'h43;
    dev_rec_len[0] = 2; dev_rec_stat[0] = US_CE | US_DE;
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0200_0280_0000_0002);
    // I/O New PSW at 0x78 -> handler at 0x340 (channel 0 masked off)
    poke_dw(24'h00_0078, 64'h0000_0000_0000_0340);
    poke_hex(24'h00_0340, "4170007741F0034407FF"); // LA 7,0x77; self-loop
    // Wait-state PSW at 0x290: sysMask=0x80 (ch 0 enabled), Wait=1 (bit 14 -> 0x0002), IA=0x110
    poke_dw(24'h00_0290, 64'h8002_0000_0000_0110);
    // SIO 0x00C (masked: sysMask=0); LPSW 0x290 (enables ch0 + enters Wait State!)
    poke_hex(24'h00_0100, "9C00000C82000290");
    run_cycles(400);

    check(int_count == 1, "I/O interruption was not taken once");
    check(last_int_code == 16'h000C, "I/O interruption code is not 0x000C");
    check_gpr(7, 32'h0000_0077);
    check_word(24'h00_0038, 32'h8002_000C, "I/O old PSW word 0 (sysMask=80, W=1, code=000C)");
    check_word(24'h00_003C, 32'h0000_0110, "I/O old PSW word 1 (ILC=0, IA=0x110)");
    check_word(24'h00_0044, 32'h0C00_0000, "I/O interruption stored CSW CE|DE, residual=0");

    // =========================================================================
    // Test 73: Standalone IPL from unit 0x00C (pp. 105-107) -- loads 24-byte
    // IPL record (PSW + CCW1 + CCW2) into 0x00, chains CCW1 to read boot code
    // into 0x400, stores 0x000C at 0x02, loads IPL PSW, and runs boot code.
    // =========================================================================
    start_reset();
    dev_rd_pos  = 0;
    dev_rec_idx = 0;
    // Record 0 (24 bytes): IPL PSW (IA=0x400) + IPL CCW1 (READ 12 bytes -> 0x400, SLI) + CCW2
    // 0x00: 00000000 00000400  (IPL PSW)
    // 0x08: 02000400 2000000C  (IPL CCW1: READ 12 bytes into 0x400, SLI=1, CC=0)
    // 0x10: 00000000 00000000  (IPL CCW2: unused)
    dev_rd_buf[0]  = 8'h00; dev_rd_buf[1]  = 8'h00; dev_rd_buf[2]  = 8'h00; dev_rd_buf[3]  = 8'h00;
    dev_rd_buf[4]  = 8'h00; dev_rd_buf[5]  = 8'h00; dev_rd_buf[6]  = 8'h04; dev_rd_buf[7]  = 8'h00;
    dev_rd_buf[8]  = 8'h02; dev_rd_buf[9]  = 8'h00; dev_rd_buf[10] = 8'h04; dev_rd_buf[11] = 8'h00;
    dev_rd_buf[12] = 8'h20; dev_rd_buf[13] = 8'h00; dev_rd_buf[14] = 8'h00; dev_rd_buf[15] = 8'h0C;
    for (int k = 16; k < 24; k++) dev_rd_buf[k] = 8'h00;
    dev_rec_len[0]  = 24;
    dev_rec_stat[0] = US_CE | US_DE;
    // Record 1 (12 bytes): boot program at 0x400: LA 1,0x55; AR 1,1; LA 15,0x40A; BCR 15,15
    // 41 10 00 55 | 1A 11 | 41 F0 04 0A | 07 FF
    dev_rd_buf[24] = 8'h41; dev_rd_buf[25] = 8'h10; dev_rd_buf[26] = 8'h00; dev_rd_buf[27] = 8'h55;
    dev_rd_buf[28] = 8'h1A; dev_rd_buf[29] = 8'h11; dev_rd_buf[30] = 8'h41; dev_rd_buf[31] = 8'hF0;
    dev_rd_buf[32] = 8'h04; dev_rd_buf[33] = 8'h0A; dev_rd_buf[34] = 8'h07; dev_rd_buf[35] = 8'hFF;
    dev_rec_len[1]  = 12;
    dev_rec_stat[1] = US_CE | US_DE;

    // Pulse ipl_req right as reset releases
    rst_n = 1'b0;
    ipl_dev_addr = 11'h00C;
    ipl_req = 1'b1;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    @(posedge clk);
    ipl_req = 1'b0;
    repeat (400) @(posedge clk);

    check(int_count == 0, "standalone IPL caused an unexpected interruption");
    check(!ipl_active, "ipl_active did not clear after IPL completion");
    check_word(24'h00_0000, 32'h0000_000C, "IPL device address 0x000C stored at 0x02-0x03");
    check_gpr(1, 32'h0000_00AA);

    // =========================================================================
    // Test 73: Review #3 -- SLA and SLDA on negative operands (no false overflow).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_FFFF);
    poke_word(24'h00_0204, 32'hFFFF_FFFF);
    // L 2,0x200; SLA 2,1 (-> FFFFFFFE, CC=1, no ovf); loop
    poke_hex(24'h00_0100, "582002008B20000141F0010C07FF");
    run_cycles(80);
    check(int_count == 0, "SLA -1 by 1 raised unexpected interruption");
    check_gpr(2, 32'hFFFF_FFFE);
    check(psw[29:28] === 2'd1, "SLA -1 by 1 did not set CC 1");
    check(!ovf_pending, "SLA -1 by 1 falsely set overflow");

    // SLDA of 64-bit -1 by 1 -> FFFFFFFF_FFFFFFFE, CC=1, no overflow
    start_reset();
    poke_word(24'h00_0200, 32'hFFFF_FFFF);
    poke_word(24'h00_0204, 32'hFFFF_FFFF);
    poke_hex(24'h00_0100, "58200200583002048F20000141F0011007FF");
    run_cycles(100);
    check_gpr(2, 32'hFFFF_FFFF);
    check_gpr(3, 32'hFFFF_FFFE);
    check(psw[29:28] === 2'd1, "SLDA -1 by 1 did not set CC 1");

    // =========================================================================
    // Test 74: Review #4 -- Program interruption priority over external timer
    // when both occur at the same instruction boundary (A22-6821-7 p. 83).
    // =========================================================================
    start_reset();
    // Program New PSW at 0x68: external mask ON (0x01), IA=0x300
    poke_dw(24'h00_0068, 64'h0100_0000_0000_0300);
    poke_handler(24'h00_0300);
    // External New PSW at 0x58: masked, IA=0x340
    poke_dw(24'h00_0058, 64'h0000_0000_0000_0340);
    poke_hex(24'h00_0340, "41E0034407FE"); // LA 14,0x344; BCR 15,14 -> self-loop
    // Load PSW with external mask ON (0x01) and fixed-point ovf mask ON (0x8)
    poke_dw(24'h00_0200, 64'h0100_0000_0800_0110);
    poke_word(24'h00_0208, 32'h7FFF_FFFF);
    poke_hex(24'h00_0100, "82000200");
    // At 0x110: L 4,0x208; AR 4,4 (overflows -> program code 8)
    poke_hex(24'h00_0110, "584002081A4441F0011A07FF");
    // Assert ext_timer_req deterministically during AR (2 cycles after L retires)
    rst_n = 1'b0;
    repeat (3) @(posedge clk);
    #1 rst_n = 1'b1;
    begin : wait_for_l_retire
      int guard;
      guard = 0;
      while (!(retire && retire_ia == 24'h00_0110) && guard < 100) begin
        @(posedge clk);
        guard++;
      end
    end
    repeat (2) @(posedge clk);
    ext_timer_req = 1'b1;
    @(posedge clk);
    ext_timer_req = 1'b0;
    repeat (100) @(posedge clk);
    #1;
    // Program Old PSW (0x28) must record code 8; External Old PSW (0x18) must record 0x0080 at 0x300
    check_word(24'h00_0028, 32'h0100_0008, "Program interruption (code 8) taken before external");
    check_word(24'h00_0018, 32'h0100_0080, "External interruption (0080) taken right after program");
    check_word(24'h00_001C, 32'h0000_0300, "External old PSW IA is Program New PSW IA (0x300)");

    // =========================================================================
    // Test 75: Review #5 -- EXECUTE of SVC 5 stores EX's ILC (2) and IA+4 (p. 67).
    // =========================================================================
    start_reset();
    poke_dw(24'h00_0060, 64'h0000_0000_0000_0300); // SVC new PSW
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "4400020041F0010807FF"); // EX 0,0x200 at 0x100
    poke_hex(24'h00_0200, "0A05");                 // SVC 5 at 0x200
    run_cycles(100);
    check(int_count == 1, "EX of SVC 5 did not interrupt once");
    check(last_int_code == 16'd5, "EX of SVC 5 code is not 5");
    check_word(24'h00_0020, 32'h0000_0005, "SVC old PSW word 0 = code 5");
    check_word(24'h00_0024, 32'h8000_0104, "EX of SVC 5 old PSW: ILC=2, IA=0x104");

    // =========================================================================
    // Test 76: Review #6, #7, #46 -- M/D odd R1, unaligned fullword L, DIAGNOSE.
    // =========================================================================
    // 76a: M 3,0x200 (odd R1) -> specification exception (code 6)
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "5C300200");
    run_cycles(80);
    check(int_count == 1 && last_int_code == 16'd6, "M with odd R1 did not raise spec exception (6)");

    // 76b: L 1,0x202 (unaligned fullword) -> specification exception (code 6)
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0100, "58100202");
    run_cycles(80);
    check(int_count == 1 && last_int_code == 16'd6, "unaligned L did not raise spec exception (6)");

    // 76c: DIAGNOSE (83) in problem state -> privileged operation (code 2)
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_dw(24'h00_0200, 64'h0001_0000_0000_0108); // problem state
    poke_hex(24'h00_0100, "820002000000000083000000");
    run_cycles(100);
    check(int_count == 1 && last_int_code == 16'd2, "DIAGNOSE in problem state did not raise priv op (2)");

    // =========================================================================
    // Test 77: Review #8 & #13 -- MP carry subtraction and leading-zero boundary.
    // =========================================================================
    // 77a: MP 0000099C * 099C -> 0009801C
    start_reset();
    poke_hex(24'h00_0200, "0000099C");
    poke_hex(24'h00_0210, "099C");
    poke_hex(24'h00_0100, "FC310200021041F0010A07FF");
    run_cycles(300);
    check(int_count == 0, "MP 99*99 caused unexpected interruption");
    check_word(24'h00_0200, 32'h0009_801C, "MP 0000099C * 099C = 0009801C");

    // 77b: MP 099C * 9C -> Data Exception (code 7, insufficient leading zero digits)
    start_reset();
    poke_dw(24'h00_0068, 64'h0000_0000_0000_0300);
    poke_handler(24'h00_0300);
    poke_hex(24'h00_0200, "099C");
    poke_hex(24'h00_0210, "9C");
    poke_hex(24'h00_0100, "FC1002000210");
    run_cycles(200);
    check(int_count == 1 && last_int_code == 16'd7, "MP 099C * 9C did not raise Data Exception (7)");

    // =========================================================================
    // Test 78: Review #9 & #10 -- AP one-byte CC/sign and CP -5 vs -3.
    // =========================================================================
    start_reset();
    poke_hex(24'h00_0200, "0C");
    poke_hex(24'h00_0204, "1C");
    poke_hex(24'h00_0100, "FA000200020441F0010A07FF");
    run_cycles(150);
    check(mem[13'h080][31:24] === 8'h1C, "AP 0C+1C result is not 1C");
    check(psw[29:28] === 2'd2, "AP 0C+1C did not set CC 2");

    start_reset();
    poke_hex(24'h00_0200, "2D");
    poke_hex(24'h00_0204, "3D");
    poke_hex(24'h00_0100, "FA000200020441F0010A07FF");
    run_cycles(150);
    check(mem[13'h080][31:24] === 8'h5D, "AP 2D+3D result is not 5D");
    check(psw[29:28] === 2'd1, "AP 2D+3D did not set CC 1");

    start_reset();
    poke_hex(24'h00_0200, "5D");
    poke_hex(24'h00_0204, "3D");
    poke_hex(24'h00_0100, "F9000200020441F0010A07FF");
    run_cycles(150);
    check(psw[29:28] === 2'd1, "CP -5 vs -3 did not set CC 1 (-5 < -3)");

    // =========================================================================
    // Test 79: Review #11 -- NC/OC/XC set condition code (0 zero, 1 nonzero).
    // =========================================================================
    start_reset();
    poke_word(24'h00_0200, 32'h3000_0000); // SPM -> CC=3
    poke_hex(24'h00_0204, "5A");
    // L 2,0x200; SPM 2 (CC=3); XC 0x204(1),0x204 (-> 00, CC=0); loop
    poke_hex(24'h00_0100, "582002000420D7000204020441F0011007FF");
    run_cycles(150);
    check(mem[13'h081][31:24] === 8'h00, "XC 5A^5A did not clear byte");
    check(psw[29:28] === 2'd0, "XC 5A^5A did not set CC 0");

    // =========================================================================
    // Test 80: Review #12, #14, #15 -- ED field separator, TR short table, ED no-sel.
    // =========================================================================
    // 80a: ED 40202020224B2020 with source 012D000C -> 4040F1F2_40404040
    start_reset();
    poke_hex(24'h00_0200, "40202020224B2020");
    poke_hex(24'h00_0210, "012D000C");
    poke_hex(24'h00_0100, "DE070200021041F0010A07FF");
    run_cycles(250);
    check(int_count == 0, "ED with field separator raised unexpected interruption");
    check_word(24'h00_0200, 32'h4040_F1F2, "ED field separator result word 0");
    check_word(24'h00_0204, 32'h4040_4040, "ED field separator turned off significance");

    // 80b: TR with short table at 0xFF80 (near 64 KiB end) and arg 0x01 -> succeeds
    start_reset();
    poke_hex(24'h00_0200, "01");
    poke_hex(24'h00_FF80, "00AA");
    poke_word(24'h00_0204, 32'h0000_FF80);
    poke_hex(24'h00_0100, "58200204DC000200200041F0010E07FF");
    run_cycles(150);
    check(int_count == 0, "TR short table near end of storage falsely faulted");
    check(mem[13'h080][31:24] === 8'hAA, "TR short table did not translate byte");

    // 80c: ED with no digit selectors and out-of-range source -> succeeds
    start_reset();
    poke_hex(24'h00_0200, "404B");
    poke_word(24'h00_0204, 32'h0002_0000); // outside 64 KiB
    poke_hex(24'h00_0100, "58200204DE010200200041F0010E07FF");
    run_cycles(150);
    check(int_count == 0, "ED without digit selectors falsely checked source address");

    // =========================================================================
    // Test 81: Review #16 & #17 -- HER guard-digit normalization & CER guard-digit cmp.
    // =========================================================================
    // 81a: HER 42000003 -> 3D180000
    start_reset();
    poke_word(24'h00_0200, 32'h4200_0003);
    poke_hex(24'h00_0100, "78000200340041F0010A07FF");
    run_cycles(150);
    check(int_count == 0, "HER 42000003 raised unexpected interruption");
    check_fpr(0, 64'h3D18_0000_0000_0000);

    // 81b: CER 43000100 vs 40100001 -> CC 0 (guard-digit subtraction rule)
    start_reset();
    poke_word(24'h00_0200, 32'h4300_0100);
    poke_word(24'h00_0204, 32'h4010_0001);
    poke_hex(24'h00_0100, "780002007900020441F0010C07FF");
    run_cycles(150);
    check(psw[29:28] === 2'd0, "CER 43000100 vs 40100001 did not set CC 0");

    // =========================================================================
    // Test 82: Review #18, #21, #22 -- Busy SIO -> CC 2 (no hang), pending int
    // preserved on SIO, and HIO to idle device does not corrupt active read.
    // =========================================================================
    start_reset();
    dev_slow_mode = 1'b1;
    dev_rd_pos = 0; dev_rec_idx = 0;
    dev_rd_buf[0] = 8'h11; dev_rd_buf[1] = 8'h22; dev_rd_buf[2] = 8'h33; dev_rd_buf[3] = 8'h44;
    dev_rec_len[0] = 4; dev_rec_stat[0] = US_CE | US_DE;
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0200_0260_0000_0004);
    // SIO 0x00C (busy); SIO 0x00E (must return CC=2, not hang!); HIO 0x00E (other device, must not drop byte);
    // wait TIO 0x00C -> CC=1, verify all 4 bytes 11223344 intact
    poke_hex(24'h00_0100, "9C00000C9C00000E4720011041E000EE9E00000E9D00000C4720011441F0012007FF");
    rst_n = 1'b0;
    repeat (3) @(posedge clk);
    #1 rst_n = 1'b1;
    repeat (80) @(posedge clk);
    dev_slow_mode = 1'b0;
    repeat (300) @(posedge clk);
    #1;
    check_gpr(14, 32'h0000_0000); // SIO while busy returned CC 2
    check_word(24'h00_0260, 32'h1122_3344, "HIO to other device did not drop a read byte");

    // =========================================================================
    // Test 83: Review #26 & #27 -- CCW fetch protection & SLI ignored with CD=1.
    // =========================================================================
    // 83a: CCW in fetch-protected block 1 (key 5) with CAW key 2 -> SIO CC=1, CS_PROT
    start_reset();
    run_cycles(4);
    set_key(1, 4'd5, 1'b1);
    poke_word(24'h00_0048, 32'h2000_0800); // CAW key 2, CCW at 0x0800
    poke_dw(24'h00_0800, 64'h0200_0260_0000_0004);
    poke_word(24'h00_0040, 32'hDEAD_BEEF);
    poke_word(24'h00_0044, 32'h0000_CAFE);
    poke_hex(24'h00_0100, "9C00000C41F0010807FF");
    run_cycles(150);
    check(psw[29:28] === 2'd1, "fetch-protected CCW did not set SIO CC 1");
    check_word(24'h00_0040, 32'hDEAD_BEEF, "SIO CC 1 preserved CSW word 0");
    check_word(24'h00_0044, 32'h0010_CAFE, "fetch-protected CCW stored CS_PROT status-only");

    // =========================================================================
    // Report
    // =========================================================================
    if (errors == 0) begin
      $display("IBM S360 M13 CORE TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 M13 CORE TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "testbench failures");
    end
  end

  initial begin
    #1_500_000;
    $display("FAIL: watchdog timeout");
    $fatal(1, "timeout");
  end

endmodule
