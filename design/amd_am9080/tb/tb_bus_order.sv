`timescale 1ns/1ps
// Directed, oracle-independent bus-order checks for the functional AMD Am9080A top.
// Expected sequences come from the AMD 1977 8080A/9080A MOS Microprocessor Handbook:
// status Table 2-1 (p. 2-4), Null cycle (p. 2-7, Fig 2-18 p. 2-14), Halt Acknowledge
// (p. 2-7, Fig 2-15 p. 2-12), injected XTHL exclusion (pp. 2-12, 2-14), undefined
// opcodes (p. 3-2) and XTHL execution states (p. 3-62); see spec/spec.md.
module tb_bus_order;
  logic clk=0, rst_n=0, ready=1, int_i=0, hold_i=0;
  logic req, write_en, io, intack, inte, hlda, halted, retire, fault;
  logic [15:0] addr, pc, sp;
  logic [7:0] wdata, rdata, status, flags;
  logic [55:0] regs;
  logic [7:0] memory [0:65535];
  logic [7:0] inj [0:3];
  int inj_idx=0;
  amd_am9080 dut (.clk(clk), .rst_n(rst_n), .bus_ready_i(ready), .bus_rdata_i(rdata),
      .int_i(int_i), .hold_i(hold_i), .bus_req_o(req), .bus_write_o(write_en),
      .bus_io_o(io), .bus_intack_o(intack), .bus_addr_o(addr), .bus_wdata_o(wdata),
      .bus_status_o(status), .inte_o(inte), .hlda_o(hlda), .halted_o(halted),
      .retire_o(retire), .fault_o(fault), .pc_o(pc), .sp_o(sp), .regs_o(regs), .flags_o(flags));
  always_comb rdata = intack ? inj[inj_idx] : io ? 8'h00 : memory[addr];

  // Accepted-transfer log: one entry per cycle with REQ and READY and no HLDA.
  logic [15:0] l_addr [0:63];
  logic l_wr [0:63];
  logic l_ack [0:63];
  logic [7:0] l_stat [0:63];
  logic [7:0] l_data [0:63];
  int nlog=0, retires=0, cycles=0, errors=0, total_errors=0, tests=0, failed=0;
  int ready_mode=0, hold_lo=-1, hold_hi=-1, drop_at_retire=-1;
  logic hlda_seen;
  string cur;

  task automatic fail(input string msg);
    errors++;
    $display("  FAIL[%s]: %s", cur, msg);
  endtask

  logic counted=0;
  task automatic tick;
    logic do_wr, do_ack;
    logic [15:0] wr_addr;
    logic [7:0] wr_data;
    do_wr=0; do_ack=0; wr_addr=0; wr_data=0;
    // Sample the bus exactly as the system would at the clock edge.
    if (retire && !counted) begin
      retires++; counted=1;
      if (drop_at_retire==retires) int_i=0;
    end
    if (hlda) begin
      hlda_seen=1;
      if (req) fail("bus_req_o asserted during HLDA");
    end
    if (req && ready && !hlda) begin
      if (nlog<64) begin
        l_addr[nlog]=addr; l_wr[nlog]=write_en; l_ack[nlog]=intack; l_stat[nlog]=status;
        l_data[nlog]=write_en ? wdata : rdata;
      end
      nlog++;
      if (io) fail("unexpected I/O transfer");
      do_wr=write_en; wr_addr=addr; wr_data=wdata; do_ack=intack;
    end
    #5 clk=1; #5 clk=0;
    counted=0;
    if (do_wr) memory[wr_addr]=wr_data;
    if (do_ack && inj_idx<3) inj_idx++;
    #1; // let combinational rdata settle before the next sample
    cycles++;
    ready = (ready_mode==0) ? 1'b1 : (cycles%3==2);
    hold_i = (hold_lo>=0 && cycles>=hold_lo && cycles<hold_hi) ? ((cycles-hold_lo)%11<5) : 1'b0;
  endtask

  task automatic loadp(input int a, input string s);
    int n, v, pos;
    string t;
    t=s; pos=a;
    while (t.len()>=2) begin
      n=$sscanf(t,"%h",v);
      if (n!=1 || v<0 || v>255) break;
      memory[pos]=8'(v); pos++;
      if (t.len()>3) t=t.substr(3,t.len()-1); else t="";
    end
  endtask

  task automatic begin_test(input string name, input string prog);
    cur=name; errors=0; tests++;
    foreach (memory[i]) memory[i]=8'h76;
    loadp(0,prog);
    nlog=0; retires=0; inj_idx=0; ready_mode=0; hold_lo=-1; hold_hi=-1; drop_at_retire=-1;
    int_i=0; hold_i=0; ready=1; rst_n=0; hlda_seen=0;
    repeat (3) tick();
    rst_n=1;
    nlog=0; retires=0; inj_idx=0; hlda_seen=0;
  endtask

  task automatic end_test;
    if (errors==0) $display("PASS: %s", cur);
    else begin $display("FAIL: %s (%0d errors)", cur, errors); failed++; total_errors+=errors; end
  endtask

  task automatic run_retires(input int target, input int max_cycles);
    int n;
    n=0;
    while (retires+((retire && !counted) ? 1 : 0)<target && n<max_cycles) begin tick(); n++; end
    // Stop in the retire cycle (before its clock edge) so inputs can change for the next boundary.
    if (retire && !counted) begin retires++; counted=1; end
    if (retires<target) fail($sformatf("timeout waiting for retire %0d (fault=%b pc=%h)", target, fault, pc));
  endtask

  task automatic run_halt(input int max_cycles);
    int n;
    n=0;
    while (!halted && n<max_cycles) begin tick(); n++; end
    if (!halted) fail($sformatf("timeout waiting for halt (fault=%b pc=%h)", fault, pc));
  endtask

  task automatic run_fault(input int max_cycles);
    int n;
    n=0;
    while (!fault && n<max_cycles) begin tick(); n++; end
    if (!fault) fail($sformatf("timeout waiting for fault (pc=%h halted=%b)", pc, halted));
  endtask

  task automatic clear_log;
    nlog=0; retires=0;
  endtask

  task automatic expect_n(input int n);
    if (nlog!=n) fail($sformatf("expected %0d transfers, saw %0d", n, nlog));
  endtask

  task automatic chk(input int i, input logic [15:0] a, input logic wr, input logic ack,
                     input logic [7:0] st, input logic [7:0] d);
    if (i>=nlog || i>=64) fail($sformatf("missing transfer %0d", i));
    else if (l_addr[i]!==a || l_wr[i]!==wr || l_ack[i]!==ack || l_stat[i]!==st || l_data[i]!==d)
      fail($sformatf("transfer %0d: got addr=%h wr=%b ack=%b st=%h d=%h, want addr=%h wr=%b ack=%b st=%h d=%h",
                     i, l_addr[i], l_wr[i], l_ack[i], l_stat[i], l_data[i], a, wr, ack, st, d));
  endtask

  task automatic show_log;
    for (int i=0; i<nlog && i<64; i++)
      $display("    trace[%0d] addr=%h %s ack=%b status=%h data=%h", i, l_addr[i],
               l_wr[i] ? "WR" : "RD", l_ack[i], l_stat[i], l_data[i]);
  endtask

  // ---- Undocumented opcode validity-fault boundary (AMD handbook p. 3-2) ----
  task automatic undef_fault_test(input logic [7:0] op);
    begin_test($sformatf("undefined %02h raises sticky fault", op), {$sformatf("%02h",op)," 00 00"});
    run_fault(50);
    repeat (3) tick();
    expect_n(1);
    chk(0,16'h0000,0,0,8'ha2,op);
    if (!fault || req || retire || pc!==16'h0001) fail("expected sticky fault with bus suppressed");
    end_test();
  endtask

  // ---- XTHL (AMD handbook 3-62: M2 rd SP, M3 rd SP+1, M4 wr H to SP+1, M5 wr L to SP) ----
  task automatic xthl_test(input string name, input logic [15:0] spv, input bit stalls);
    logic [7:0] rd0, rd1;
    logic [7:0] f0;
    logic [23:0] cde0;
    string prog;
    prog=$sformatf("31 %02h %02h 21 34 12 E3", spv[7:0], spv[15:8]);
    begin_test(name, prog);
    run_retires(2, 200);
    // Set after setup: with SP=FFFF the high byte lives at 0000, inside the program.
    memory[spv]=8'hAA; memory[16'(spv+16'd1)]=8'hBB;
    rd0=memory[spv]; rd1=memory[16'(spv+16'd1)];
    f0=flags; cde0=regs[39:16]; clear_log();
    if (stalls) begin ready_mode=1; hold_lo=cycles+2; hold_hi=cycles+200; end
    run_retires(1, 2000);
    expect_n(5);
    chk(0,16'h0006,0,0,8'ha2,8'hE3);
    chk(1,spv,0,0,8'h86,rd0);
    chk(2,16'(spv+16'd1),0,0,8'h86,rd1);
    chk(3,16'(spv+16'd1),1,0,8'h04,8'h12);
    chk(4,spv,1,0,8'h04,8'h34);
    if (regs[15:0]!=={rd1,rd0}) fail($sformatf("HL=%h want %h", regs[15:0], {rd1,rd0}));
    if (regs[39:16]!==cde0) fail("C/D/E changed by XTHL");
    if (sp!==spv) fail("SP changed");
    if (flags!==f0) fail("flags changed");
    if (pc!==16'h0007) fail($sformatf("PC=%h want 0007", pc));
    if (memory[spv]!==8'h34 || memory[16'(spv+16'd1)]!==8'h12) fail("final memory wrong");
    if (stalls && !hlda_seen) fail("HOLD never granted during stalled XTHL");
    if (fault) fail("fault");
    if (failed==0 && errors!=0) show_log();
    end_test();
  endtask

  // ---- Injected instruction helpers ----
  // Setup program: LXI SP,8000; EI; NOP -> interrupted PC=0005.
  // AMD handbook Table 2-1 (2-4), 2-7 & Fig 2-18 (2-14): M1 is 23h, M2/M3 are Null (02h).
  task automatic inject(input string name, input logic [7:0] b0, input logic [7:0] b1, input logic [7:0] b2);
    begin_test(name, "31 00 80 FB 00");
    run_retires(3, 200);
    clear_log();
    inj[0]=b0; inj[1]=b1; inj[2]=b2; inj[3]=8'h00; inj_idx=0;
    int_i=1;
    run_retires(1, 200);
  endtask

  task automatic inject_call_test(input string name, input logic [7:0] op);
    inject(name, op, 8'h34, 8'h12);
    expect_n(5);
    chk(0,16'h0005,0,1,8'h23,op);
    chk(1,16'h0005,0,1,8'h02,8'h34);
    chk(2,16'h0005,0,1,8'h02,8'h12);
    chk(3,16'h7FFF,1,0,8'h04,8'h00);
    chk(4,16'h7FFE,1,0,8'h04,8'h05);
    if (pc!==16'h1234) fail($sformatf("PC=%h want 1234", pc));
    if (sp!==16'h7FFE) fail("SP");
    if (inte) fail("INTE not cleared");
    if (fault) fail("fault");
    end_test();
  endtask

  task automatic inject_jmp_test(input string name, input logic [7:0] op);
    inject(name, op, 8'h00, 8'h20);
    expect_n(3);
    chk(0,16'h0005,0,1,8'h23,op);
    chk(1,16'h0005,0,1,8'h02,8'h00);
    chk(2,16'h0005,0,1,8'h02,8'h20);
    if (pc!==16'h2000 || sp!==16'h8000 || inte || fault) fail("JMP state");
    end_test();
  endtask

  initial begin
    foreach (inj[i]) inj[i]=0;
    // ---- Undocumented opcodes (model-validity fault boundary, handbook 3-2) ----
    undef_fault_test(8'h08); undef_fault_test(8'h10); undef_fault_test(8'h18); undef_fault_test(8'h20);
    undef_fault_test(8'h28); undef_fault_test(8'h30); undef_fault_test(8'h38);
    undef_fault_test(8'hCB); undef_fault_test(8'hD9);
    undef_fault_test(8'hDD); undef_fault_test(8'hED); undef_fault_test(8'hFD);

    // ---- XTHL ----
    xthl_test("XTHL SP=8000", 16'h8000, 0);
    xthl_test("XTHL SP=FFFF wrap", 16'hFFFF, 0);
    xthl_test("XTHL SP=8000 READY stalls and HOLD", 16'h8000, 1);
    xthl_test("XTHL SP=FFFF READY stalls and HOLD", 16'hFFFF, 1);

    // ---- Injected XTHL (explicitly excluded by AMD handbook pp. 2-12, 2-14) ----
    begin_test("injected XTHL raises sticky fault", "31 00 80 21 34 12 FB 00");
    run_retires(4, 200);
    clear_log();
    inj[0]=8'hE3; inj_idx=0; int_i=1;
    run_fault(50);
    repeat (3) tick();
    expect_n(1);
    chk(0,16'h0008,0,1,8'h23,8'hE3);
    if (!fault || req || retire || pc!==16'h0008 || inte) fail("injected XTHL fault state");
    end_test();

    // ---- Interrupts and AMD Null cycles (02h) ----
    inject("injected RST7", 8'hFF, 0, 0);
    expect_n(3);
    chk(0,16'h0005,0,1,8'h23,8'hFF);
    chk(1,16'h7FFF,1,0,8'h04,8'h00);
    chk(2,16'h7FFE,1,0,8'h04,8'h05);
    if (pc!==16'h0038 || inte || fault) fail("RST7 state");
    end_test();
    inject_call_test("injected CALL (AMD Null 02h)", 8'hCD);
    inject_jmp_test("injected JMP (AMD Null 02h)", 8'hC3);
    inject("injected MVI B,55 (AMD Null 02h)", 8'h06, 8'h55, 0);
    expect_n(2);
    chk(0,16'h0005,0,1,8'h23,8'h06);
    chk(1,16'h0005,0,1,8'h02,8'h55);
    if (pc!==16'h0005 || regs[47:40]!==8'h55 || fault) fail("MVI state");
    end_test();
    begin
      logic [7:0] a0;
      begin_test("injected ADI 01 (AMD Null 02h)", "31 00 80 FB 00");
      run_retires(3, 200); clear_log();
      a0=regs[55:48];
      inj[0]=8'hC6; inj[1]=8'h01; inj_idx=0; int_i=1;
      run_retires(1, 200);
      expect_n(2);
      chk(0,16'h0005,0,1,8'h23,8'hC6);
      chk(1,16'h0005,0,1,8'h02,8'h01);
      if (pc!==16'h0005 || regs[55:48]!==8'(a0+8'h01) || fault) fail("ADI state");
      end_test();
    end
    inject("injected LXI H,ABCD (AMD Null 02h)", 8'h21, 8'hCD, 8'hAB);
    expect_n(3);
    chk(0,16'h0005,0,1,8'h23,8'h21);
    chk(1,16'h0005,0,1,8'h02,8'hCD);
    chk(2,16'h0005,0,1,8'h02,8'hAB);
    if (pc!==16'h0005 || regs[15:0]!==16'hABCD || fault) fail("LXI state");
    end_test();

    // EI delay: INT is recognized only after the instruction following EI.
    begin_test("EI delay then held INT, return to interrupted PC", "FB 00 00 76");
    inj[0]=8'h00; int_i=1;
    run_halt(200);
    expect_n(5);
    chk(0,16'h0000,0,0,8'ha2,8'hFB);
    chk(1,16'h0001,0,0,8'ha2,8'h00);
    chk(2,16'h0002,0,1,8'h23,8'h00);
    chk(3,16'h0002,0,0,8'ha2,8'h00);
    chk(4,16'h0003,0,0,8'ha2,8'h76);
    end_test();
    begin_test("DI after EI blocks INT", "FB F3 00 00 76");
    int_i=1; run_halt(200);
    expect_n(5);
    foreach (l_ack[i]) if (i<nlog && l_ack[i]) fail("unexpected interrupt acknowledge");
    if (inte || status!==8'h8a) fail("INTE or halt status");
    end_test();
    begin_test("withdrawn INT is not acknowledged", "FB 00 00 00 76");
    int_i=1; drop_at_retire=2;
    run_halt(200);
    expect_n(5);
    foreach (l_ack[i]) if (i<nlog && l_ack[i]) fail("unexpected interrupt acknowledge");
    end_test();

    // ---- HALT (AMD handbook Table 2-1 p. 2-4, p. 2-7, Fig 2-15 p. 2-12) ----
    begin_test("HLT status 8Ah, steady halt, HOLD while halted", "76");
    run_halt(100);
    repeat (3) tick();
    expect_n(1);
    chk(0,16'h0000,0,0,8'ha2,8'h76);
    if (req || status!==8'h8a || !halted) fail($sformatf("halt bus: req=%b status=%h", req, status));
    hold_i=1; hold_lo=cycles; hold_hi=cycles+1000;
    tick(); tick();
    if (!hlda || status!==8'h8a || req) fail("HOLD while halted");
    hold_lo=-1; hold_i=0; tick(); tick();
    if (hlda || !halted || status!==8'h8a) fail("HLDA release while halted");
    expect_n(1);
    end_test();
    begin_test("HLT with INTE=0 ignores INT", "76");
    int_i=1; run_halt(100); repeat (5) tick();
    expect_n(1);
    if (status!==8'h8a || !halted) fail("halt/INT with INTE=0");
    end_test();
    begin_test("EI;HLT wakes on INT with status 2Bh", "31 00 80 FB 00 76");
    run_retires(4, 200);
    repeat (3) tick();
    if (!halted || status!==8'h8a || req) fail("not in halt state");
    clear_log();
    inj[0]=8'hFF; inj_idx=0; int_i=1;
    run_retires(1, 200);
    expect_n(3);
    chk(0,16'h0006,0,1,8'h2b,8'hFF);
    chk(1,16'h7FFF,1,0,8'h04,8'h00);
    chk(2,16'h7FFE,1,0,8'h04,8'h06);
    if (pc!==16'h0038 || halted || inte || fault) fail("wake state");
    end_test();
    begin_test("HOLD and INT pending while halted", "31 00 80 FB 00 76");
    run_retires(4, 200);
    repeat (3) tick();
    clear_log();
    inj[0]=8'hFF; inj_idx=0; int_i=1; hold_i=1; hold_lo=cycles; hold_hi=cycles+4;
    run_retires(1, 200);
    if (!hlda_seen) fail("HLDA not seen");
    expect_n(3);
    chk(0,16'h0006,0,1,8'h2b,8'hFF);
    if (pc!==16'h0038) fail("wake PC");
    end_test();

    $display("BUS ORDER %s: %0d tests, %0d failed, %0d errors", failed==0 ? "PASSED" : "FAILED", tests, failed, total_errors);
    $finish;
  end
  initial begin #500000000; $display("BUS ORDER FAILED: watchdog"); $finish; end
endmodule
