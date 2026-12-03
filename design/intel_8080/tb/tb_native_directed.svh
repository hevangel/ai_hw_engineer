// Directed native-bus tests (included inside tb_native).

// ---- stimulus drivers keyed to clocks since reset release -------------------------------
int since_reset = 0;
bit hold_arm = 0, int_arm = 0;
int hold_s = 0, hold_l = 0, int_s = 0;
int stall_s = -1, stall_l = 0;
int hlda_seen = 0;
int pulse_at = -1;                 // one-clock INT pulse at this clock count (D7)
int n_inta_strobes = 0;
logic inta_prev = 0;
always @(posedge clk) begin
  if (reset_i) since_reset <= 0; else since_reset <= since_reset + 1;
  if (hold_arm) hold_i <= (since_reset >= hold_s) && (since_reset < hold_s + hold_l);
  else hold_i <= 0;
  if (int_arm) int_i <= (since_reset >= int_s) && (n_inta_cycles == 0);
  else int_i <= (pulse_at >= 0) && (since_reset == pulse_at);
  inta_prev <= inta;
  if (inta && !inta_prev) n_inta_strobes <= n_inta_strobes + 1;
  if (inta && memr) fail("MEMR and INTA strobes together");
  if (stall_s >= 0 && meas_active && rec_clk >= stall_s && rec_clk < stall_s + stall_l) ready_force <= 1;
  else ready_force <= 0;
  if (sync_o && await_first) begin first_addr <= a_o; await_first <= 0; end
  if (hlda_o && !hlda_prev) hlda_seen <= hlda_seen + 1;
end
always_comb ready_force_val = 1'b0;

task automatic stop_drivers();
  hold_arm = 0; int_arm = 0; stall_s = -1; ready_force = 0; pulse_at = -1;
endtask

// ---- A. READY stall at every position of selected instructions --------------------------
task automatic stall_tests();
  int ops [0:11];
  ops = '{8'h32, 8'h22, 8'hc5, 8'he3, 8'hcd, 8'hdb, 8'hd3, 8'h09, 8'h34, 8'h3a, 8'hc9, 8'hc0};
  for (int i = 0; i < 12; i++) begin
    int op = ops[i];
    for (int s = 0; s < 22; s++)
      for (int l = 1; l <= 4; l += 3) begin
        stall_s = s; stall_l = l;
        run_case(op, 0);
        stall_s = -1;
        // exactly one transfer per write cycle (no duplicate writes under READY low)
        begin
          int wexp = 0;
          for (int k = 0; k < exp_n[op][0]; k++) if (is_write_type(exp_type[op][0][k])) wexp++;
          if (n_w != wexp) fail($sformatf("op %02x stall %0d/%0d: %0d writes, expected %0d", op, s, l, n_w, wexp));
        end
      end
  end
endtask

// ---- B. program with hand-derived bus traffic ----------------------------------------
// 0100 MVI A,5A | 0102 STA 5000 | 0105 MVI B,11 | 0107 MVI C,22 | 0109 PUSH B | 010A LXI H,1234
// 010D XTHL | 010E SHLD 5010 | 0111 CALL 0120 | 0114 OUT 55 | 0116 IN 07 | 0118 INR M | 0119 DAD B
// 011A HLT | 0120 RET.  Setup program leaves SP=8000 HL=4000 BC=4100 DE=4200.
task automatic load_prog1();
  logic [7:0] p [0:26];
  int n;
  clear_mem(); load_setup();
  p = '{8'h3e,8'h5a, 8'h32,8'h00,8'h50, 8'h06,8'h11, 8'h0e,8'h22, 8'hc5, 8'h21,8'h34,8'h12, 8'he3,
        8'h22,8'h10,8'h50, 8'hcd,8'h20,8'h01, 8'hd3,8'h55, 8'hdb,8'h07, 8'h34, 8'h09, 8'h76};
  for (int i = 0; i < 27; i++) put(16'h0100 + i, p[i]);
  put(16'h0120, 8'hc9);
  // INR M target address HL after XTHL = 1122
endtask
int exp_wa [0:10];
int exp_wd [0:10];
int exp_wio [0:10];
task automatic init_exp1();
  exp_wa = '{16'h5000, 16'h7fff, 16'h7ffe, 16'h7fff, 16'h7ffe, 16'h5010, 16'h5011, 16'h7ffd, 16'h7ffc, 16'h5555, 16'h1122};
  exp_wd = '{8'h5a, 8'h11, 8'h22, 8'h12, 8'h34, 8'h22, 8'h11, 8'h01, 8'h14, 8'h5a, 8'h01};
  exp_wio = '{0,0,0,0,0,0,0,0,0,1,0};
endtask
task automatic check_prog1(input string tag);
  logic [55:0] r;
  init_exp1();
  r = regs_o;
  if (n_w != 11) fail($sformatf("%s: %0d writes, expected 11", tag, n_w));
  for (int i = 0; i < 11 && i < n_w; i++)
    if (wlog_a[i] !== exp_wa[i][15:0] || wlog_d[i] !== exp_wd[i][7:0] || wlog_io[i] !== exp_wio[i][0])
      fail($sformatf("%s: write %0d got %04x=%02x io%b exp %04x=%02x io%0d", tag, i, wlog_a[i], wlog_d[i], wlog_io[i], exp_wa[i], exp_wd[i], exp_wio[i]));
  // regs_o = {A,B,C,D,E,H,L}: A=5D (IN 07 -> 07^5A), B=11 C=22 D=42 E=00 H=22 L=44 (DAD B: 1122+1122)
  if (r !== {8'h5d, 8'h11, 8'h22, 8'h42, 8'h00, 8'h22, 8'h44}) fail($sformatf("%s: regs %h", tag, r));
  if (sp_o !== 16'h7ffe) fail($sformatf("%s: sp %04x", tag, sp_o));
  if (pc_o !== 16'h011b) fail($sformatf("%s: pc %04x", tag, pc_o));
  cases++;
endtask
task automatic run_prog1(input int nclk, input string tag);
  load_prog1();
  reset_meas(16'hffff);
  do_reset(3);
  clks(nclk);
  check_prog1(tag);
endtask
int base_clks = 0;
task automatic prog_tests();
  logic done_seen;
  // baseline without wait/hold
  rmode = 0;
  load_prog1(); reset_meas(16'hffff); do_reset(3);
  base_clks = 0;
  while (pc_o !== 16'h011b && base_clks < 600) begin @(posedge clk); base_clks++; end
  clks(30);
  check_prog1("prog1 baseline");
  for (int m = 1; m <= 2; m++) begin
    rmode = m;
    run_prog1(base_clks * 6 + 200, $sformatf("prog1 rmode %0d", m));
  end
  rmode = 0;
endtask

// ---- C. HOLD sweep: every start offset, three durations ---------------------------------
task automatic hold_tests();
  hold_arm = 1;
  hold_rule_en = 1;
  for (int rm = 0; rm <= 1; rm++) begin
    rmode = rm;
    for (int s = 1; s < base_clks + 4; s += (rm == 0 ? 1 : 3))
      for (int li = 0; li < 3; li++) begin
        int l = li == 0 ? 1 : li == 1 ? 2 : 5;
        hold_s = s; hold_l = l;
        hlda_seen = 0;
        run_prog1(base_clks * 5 + 80, $sformatf("hold rm%0d s%0d l%0d", rm, s, l));
        if (rm == 0 && l == 5 && s < base_clks - 8 && hlda_seen == 0) fail($sformatf("HOLD s%0d l5 never acknowledged", s));
      end
  end
  rmode = 0;
  hold_arm = 0;
  hold_rule_en = 0;
endtask

// ---- D. HALT, INT wake, EI delay, RESET --------------------------------------------------
logic [15:0] seq_addr [0:127];
int seq_type [0:127];
logic [7:0] seq_stat [0:127];
int seq_n;
always @(posedge clk) begin
  if (sync_o && !reset_i && seq_n < 128) begin seq_addr[seq_n] <= a_o; seq_type[seq_n] <= st_type(d_o); seq_stat[seq_n] <= d_o; seq_n <= seq_n + 1; end
end

task automatic halt_tests();
  int stuck;
  // D1: EI; HLT; INT wakes with RST 2. INTE is already set on halt entry.
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'h76); put(16'h0102, 8'h00); put(16'h0103, 8'h76);
  put(16'h0010, 8'h3c); put(16'h0011, 8'hc9);        // ISR at the RST 2 vector: INR A; RET
  int_byte = 8'hd7;
  reset_meas(16'hffff); seq_n = 0;
  do_reset(3);
  // READY is high throughout D1, so WAIT marks the halt state.
  // Check entry separately before measuring 40 clocks of steady HALT.
  for (int i = 0; i < 80 && !wait_o; i++) @(negedge clk);
  if (!wait_o) fail("did not enter HALT within 80 clocks");
  // halted: WAIT high, no SYNC/strobes for 40 clocks, INTE set
  stuck = 0;
  for (int i = 0; i < 40; i++) begin
    @(posedge clk);
    if (!wait_o || sync_o || dbin_o || !wr_n_o || !inte_o) stuck++;
  end
  if (stuck != 0) fail($sformatf("halt state not held (%0d bad clocks)", stuck));
  begin
    int h = -1;
    for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_M1 && seq_addr[i] == 16'h0101) h = i;
    if (h < 0 || seq_type[h+1] !== T_HALT) fail("halt entry sequence");
  end
  if (n_inta_cycles != 0) fail("INTA while halted without INT");
  int_arm = 1; int_s = since_reset + 2;
  clks(120);
  int_arm = 0;
  // sequence after halt: INTA (status 2B, address of the instruction after HLT) then ISR M1 at the vector
  begin
    bit found = 0;
    for (int i = 0; i < seq_n; i++)
      if (seq_type[i] == T_INTA) begin
        found = 1;
        if (seq_addr[i] !== 16'h0102) fail($sformatf("INTA address %04x", seq_addr[i]));
        // RST pushes PC (two STACKW cycles), then the ISR M1 at the vector
        if (i + 3 >= seq_n || seq_type[i+1] !== T_STW || seq_type[i+2] !== T_STW || seq_type[i+3] !== T_M1 || seq_addr[i+3] !== 16'h0010)
          fail("ISR not entered at 0010 via two stack writes");
      end
    if (!found) fail("INT did not wake HALT");
  end
  if (mem[16'h7fff] !== 8'h01 || mem[16'h7ffe] !== 8'h02) fail($sformatf("stacked PC %02x%02x", mem[16'h7fff], mem[16'h7ffe]));
  cases += 4;
  // D1b: the wake INTA carries status 2B (INTA + HLTA + M1) when entered from halt, 23 otherwise
  // (checked through st_type: both map to INTA; here check the exact byte on a fresh run)
  // D2: DI; HLT: INT does not wake, RESET does, and fetch restarts at 0000
  clear_mem(); load_setup();
  put(16'h0100, 8'hf3); put(16'h0101, 8'h76);
  int_byte = 8'hff;
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  int_arm = 1; int_s = 40;
  clks(150);
  if (n_inta_cycles != 0) fail("INT woke HALT with INTE=0");
  if (!wait_o || inte_o) fail("DI;HLT not in halt with INTE low");
  int_arm = 0;
  do_reset(3); clks(4);
  if (first_addr !== 16'h0000) fail($sformatf("fetch after RESET at %04x", first_addr));
  cases += 3;
  // D3: HOLD during halt: HLDA, float, return to halt state
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'h76);
  int_byte = 8'hc7; hlda_seen = 0;
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  hold_arm = 1; hold_s = 80; hold_l = 6;
  clks(120);
  hold_arm = 0;
  if (hlda_seen != 1) fail("HOLD in halt not acknowledged once");
  if (!wait_o || hlda_o) fail("did not return to halt state after HOLD");
  cases += 2;
  // D4: EI delay. INT is already pending; INTE rises with EI at 0100. The next instruction (NOP at 0101)
  // must complete regs_before the interrupt cycle: M1(0100) M1(0101) INTA(0102).
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'h00); put(16'h0102, 8'h00); put(16'h0038, 8'h76);
  int_byte = 8'hff;
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  int_arm = 1; int_s = 0;
  clks(120);
  int_arm = 0;
  begin
    int idx = -1;
    for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_M1 && seq_addr[i] == 16'h0100) idx = i;
    if (idx < 0 || seq_type[idx+1] !== T_M1 || seq_addr[idx+1] !== 16'h0101 || seq_type[idx+2] !== T_INTA || seq_addr[idx+2] !== 16'h0102)
      fail($sformatf("EI delay sequence idx=%0d n=%0d", idx, seq_n));
    if (seq_type[idx+3] !== T_STW || seq_type[idx+4] !== T_STW || seq_type[idx+5] !== T_M1 || seq_addr[idx+5] !== 16'h0038) fail("RST 7 vector");
  end
  begin
    int idx = -1;
    for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_M1 && seq_addr[i] == 16'h0100) idx = i;
    if (seq_stat[idx+1] !== 8'ha2 || seq_stat[idx+2] !== 8'h23) fail("normal INTA status must be 23h");
  end
  // D4b: INT already pending when HLT executes: halt cycle (8Ah) still occurs, then INTA with status 2Bh
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'h76); put(16'h0102, 8'h00); put(16'h0038, 8'h76);
  int_byte = 8'hff;
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  int_arm = 1; int_s = 0;
  clks(150);
  int_arm = 0;
  begin
    int idx = -1;
    for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_M1 && seq_addr[i] == 16'h0101) idx = i;
    if (idx < 0 || seq_type[idx+1] !== T_HALT || seq_stat[idx+1] !== 8'h8a || seq_type[idx+2] !== T_INTA || seq_stat[idx+2] !== 8'h2b || seq_addr[idx+2] !== 16'h0102)
      fail($sformatf("INT pending at HLT: idx %0d", idx));
  end
  cases += 3;
  // D4c: Each EI defers a pending interrupt through the next instruction.
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'hfb); put(16'h0102, 8'h00); put(16'h0038, 8'h76);
  int_byte = 8'hff;
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  int_arm = 1; int_s = 0;
  clks(120);
  int_arm = 0;
  begin
    int idx = -1;
    for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_M1 && seq_addr[i] == 16'h0100) idx = i;
    if (idx < 0 || seq_n < idx+7 ||
        seq_stat[idx+1] !== 8'ha2 || seq_addr[idx+1] !== 16'h0101 ||
        seq_stat[idx+2] !== 8'ha2 || seq_addr[idx+2] !== 16'h0102 ||
        seq_stat[idx+3] !== 8'h23 || seq_addr[idx+3] !== 16'h0103 ||
        seq_type[idx+4] !== T_STW || seq_addr[idx+4] !== 16'h7fff ||
        seq_type[idx+5] !== T_STW || seq_addr[idx+5] !== 16'h7ffe ||
        seq_type[idx+6] !== T_M1 || seq_addr[idx+6] !== 16'h0038)
      fail("EI;EI;NOP did not defer INTA to 0103 and fetch RST 7 at 0038");
    if (sp_o !== 16'h7ffe || mem[16'h7fff] !== 8'h01 || mem[16'h7ffe] !== 8'h03)
      fail("EI;EI;NOP interrupt did not push return PC 0103");
  end
  cases++;
  // D5: EI; DI; NOP... INT pending never acknowledged
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb); put(16'h0101, 8'hf3); put(16'h0102, 8'h00); put(16'h0103, 8'h00);
  reset_meas(16'hffff); seq_n = 0; do_reset(3);
  int_arm = 1; int_s = 0;
  clks(120);
  int_arm = 0;
  if (n_inta_cycles != 0) fail("INT acknowledged after EI;DI");
  cases++;
endtask

// INT at every offset: the interrupt cycle follows a complete instruction, with PC unchanged
task automatic int_sweep();
  // straight-line program of multi-cycle instructions with their byte lengths
  logic [7:0] code [0:13];
  code = '{8'hfb, 8'h21,8'h00,8'h40, 8'h22,8'h00,8'h50, 8'hc5, 8'he3, 8'h09, 8'h34, 8'h32,8'h00,8'h51};
  for (int s = 0; s < 150; s += 1) begin
    clear_mem(); load_setup();
    for (int i = 0; i < 14; i++) put(16'h0100 + i, code[i]);
    put(16'h010e, 8'h00); put(16'h0038, 8'h76);
    int_byte = 8'hff; reset_meas(16'hffff); seq_n = 0; do_reset(3);
    int_arm = 1; int_s = s;
    clks(260);
    int_arm = 0;
    // find INTA, check it follows an instruction boundary: address equals previous M1 address + length
    begin
      int idx = -1;
      for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_INTA) idx = i;
      if (idx > 0) begin
        int pl, pm;
        pm = idx - 1;
        while (pm > 0 && seq_type[pm] != T_M1) pm--;
        case (mem[seq_addr[pm]])
          8'hfb, 8'hc5, 8'he3, 8'h09, 8'h34, 8'h00: pl = 1;
          8'h21, 8'h22, 8'h32: pl = 3;
          default: pl = 0;
        endcase
        if (seq_addr[idx] !== seq_addr[pm] + pl) fail($sformatf("int s%0d: INTA at %04x after M1 %04x len %0d", s, seq_addr[idx], seq_addr[pm], pl));
      end
      if (idx < 0 && s < 50) fail($sformatf("int s%0d: never acknowledged", s));
      cases++;
    end
  end
endtask

// RESET: 3 and 5 clocks, mid-instruction, retains registers, clears INTE/HLDA, restarts at 0
task automatic reset_tests();
  logic [55:0] regs_before;
  logic [7:0] fl;
  clear_mem(); load_setup();
  put(16'h0100, 8'h3e); put(16'h0101, 8'h5a); put(16'h0102, 8'hfb); put(16'h0103, 8'h06); put(16'h0104, 8'h77);
  put(16'h0105, 8'h00); put(16'h0106, 8'h00); put(16'h0107, 8'h00); put(16'h0108, 8'h00); put(16'h0109, 8'h00);
  reset_meas(16'hffff);
  do_reset(3);
  clks(100);
  regs_before = regs_o;
  if (!inte_o) fail("EI did not set INTE regs_before reset test");
  for (int w = 3; w <= 5; w += 2) begin
    reset_i <= 1; clks(w); await_first = 1; reset_i <= 0;
    @(posedge clk);
    clks(1);
    if (inte_o) fail("INTE not cleared by RESET");
    if (hlda_o) fail("HLDA after RESET");
    clks(6);
    if (first_addr !== 16'h0000) fail($sformatf("RESET w%0d: first fetch %04x", w, first_addr));
    if (regs_before[55:48] !== 8'h5a) fail("test setup: A");
    cases += 3;
  end
  // registers retained: A=5A and B=77 still present immediately after reset (before the program reloads them)
  begin
    logic [55:0] r1;
    clear_mem(); load_setup();
    put(16'h0100, 8'h3e); put(16'h0101, 8'h5a); put(16'h0102, 8'h76);
    reset_meas(16'hffff); do_reset(3); clks(60);
    r1 = regs_o;
    reset_i <= 1; clks(3); reset_i <= 0; clks(1);
    if (regs_o !== r1) fail($sformatf("RESET changed registers %h -> %h", r1, regs_o));
    cases++;
  end
  // mid-cycle RESET while writing: no stray strobes (checked by monitor) and fetch restarts at 0
  clear_mem(); load_setup();
  put(16'h0100, 8'h32); put(16'h0101, 8'h00); put(16'h0102, 8'h50); put(16'h0103, 8'h76);
  for (int off = 40; off < 70; off++) begin
    reset_meas(16'hffff); do_reset(3);
    clks(off);
    reset_i <= 1; clks(3); await_first = 1; reset_i <= 0; clks(8);
    if (first_addr !== 16'h0000) fail($sformatf("RESET at +%0d: first fetch %04x", off, first_addr));
    cases++;
  end
endtask

// XTHL manual order (state table p. 2-18): M1 fetch, M2 read (SP), M3 read (SP+1), M4 write
// H to SP+1, M5 write L to SP. Same assertions as tb_bus_order.sv xthl_test, taken from native
// pins (status latched at SYNC, data at T3), with SP wrap and READY stalls.
task automatic xthl_order_one(input logic [15:0] spv, input int mode, input bit hold);
  logic [15:0] s1;
  s1 = spv + 16'd1;
  clear_mem(); load_setup();
  put(0, 8'h31); put(1, spv[7:0]); put(2, spv[15:8]);
  put(16'h0100, 8'h21); put(16'h0101, 8'h34); put(16'h0102, 8'h12);   // LXI H,1234
  put(16'h0103, 8'he3); put(16'h0104, 8'h76);                        // XTHL; HLT
  put(spv, 8'haa); if (s1 != 16'h0000) put(s1, 8'hbb);
  reset_meas(16'hffff); n_x = 0; rmode = mode;
  do_reset(3);
  // With SP=FFFF the high stack byte lives at 0000: poke it after the setup code has run.
  for (int i = 0; i < 2000 && pc_o != 16'h0103; i++) @(posedge clk);
  if (s1 == 16'h0000) mem[16'h0000] = 8'hbb;
  if (hold) begin
    for (int i = 0; i < 400; i++) begin
      hold_i <= (i % 23) > 15; @(posedge clk);
    end
    hold_i <= 0;
  end
  clks(260);
  rmode = 0;
  begin
    int base;
    base = -1;
    for (int i = 0; i < n_x && i < 256; i++) if (base < 0 && xlog_a[i] == 16'h0103 && xlog_s[i] == 8'ha2) base = i;
    if (base < 0 || base + 5 > n_x) fail($sformatf("XTHL SP=%04x: cycles not found (base %0d n %0d)", spv, base, n_x));
    else begin
      if (xlog_d[base] !== 8'he3) fail("XTHL: M1 opcode");
      if (xlog_s[base+1] !== 8'h86 || xlog_a[base+1] !== spv || xlog_d[base+1] !== 8'haa) fail($sformatf("XTHL SP=%04x: M2 got %02x@%04x/%02x", spv, xlog_s[base+1], xlog_a[base+1], xlog_d[base+1]));
      if (xlog_s[base+2] !== 8'h86 || xlog_a[base+2] !== s1 || xlog_d[base+2] !== 8'hbb) fail($sformatf("XTHL SP=%04x: M3 got %02x@%04x/%02x", spv, xlog_s[base+2], xlog_a[base+2], xlog_d[base+2]));
      if (xlog_s[base+3] !== 8'h04 || xlog_a[base+3] !== s1 || xlog_d[base+3] !== 8'h12) fail($sformatf("XTHL SP=%04x: M4 must write H to SP+1 first, got %02x@%04x/%02x", spv, xlog_s[base+3], xlog_a[base+3], xlog_d[base+3]));
      if (xlog_s[base+4] !== 8'h04 || xlog_a[base+4] !== spv || xlog_d[base+4] !== 8'h34) fail($sformatf("XTHL SP=%04x: M5 must write L to SP second, got %02x@%04x/%02x", spv, xlog_s[base+4], xlog_a[base+4], xlog_d[base+4]));
      if (xlog_a[base+5] !== 16'h0104) fail($sformatf("XTHL SP=%04x: next fetch %04x", spv, xlog_a[base+5]));
    end
  end
  if (mem[spv] !== 8'h34 || mem[s1] !== 8'h12) fail($sformatf("XTHL SP=%04x: final memory %02x %02x", spv, mem[spv], mem[s1]));
  if (regs_o[15:0] !== {8'hbb, 8'haa}) fail($sformatf("XTHL SP=%04x: HL=%04x", spv, regs_o[15:0]));
  if (sp_o !== spv) fail("XTHL: SP changed");
  cases++;
endtask
task automatic xthl_order_tests();
  for (int m = 0; m < 3; m++) begin
    xthl_order_one(16'h8000, m, 0);
    xthl_order_one(16'hffff, m, 0);
  end
  xthl_order_one(16'h8000, 1, 1);
  xthl_order_one(16'hffff, 2, 1);
endtask


// ---- E. CALL supplied by the interrupting device (systems manual p. 5-8: "When using CALL
// as an Interrupt instruction the 8228 will generate an INTA pulse for each of the three
// bytes"). The 8228 fixture derives INTA from status D0 and DBIN, so all three bytes must be
// read with INTA status (23h, then 03h, 03h), PC unchanged, no MEMR strobe, then the CALL
// pushes the interrupted PC and the ISR is fetched at the supplied address.
task automatic int_call_one(input logic [7:0] opc, input int mode);
  int strobes0;
  clear_mem(); load_setup();
  put(16'h0100, 8'hfb);
  for (int i = 1; i < 16; i++) put(16'h0100 + i, 8'h00);
  put(16'h0110, 8'h76);
  put(16'h0123, 8'h76);                               // ISR: HLT
  int_byte = opc; int_tail = '{8'h23, 8'h01};         // CALL 0123
  reset_meas(16'hffff); seq_n = 0; rmode = mode;
  do_reset(3);
  strobes0 = n_inta_strobes;
  int_arm = 1; int_s = 30;
  clks(mode == 0 ? 220 : 900);
  int_arm = 0; rmode = 0;
  begin
    int idx = -1;
    for (int i = 0; i < seq_n; i++) if (idx < 0 && seq_type[i] == T_INTA) idx = i;
    if (idx < 0 || idx + 5 >= seq_n) fail($sformatf("int CALL %02x m%0d: INTA sequence not found", opc, mode));
    else begin
      logic [15:0] ret;
      ret = seq_addr[idx];
      if (seq_stat[idx] !== 8'h23) fail($sformatf("int CALL %02x: M1 status %02x", opc, seq_stat[idx]));
      for (int k = 1; k <= 2; k++)
        if (seq_type[idx+k] !== T_INTO || seq_stat[idx+k] !== 8'h03 || seq_addr[idx+k] !== ret)
          fail($sformatf("int CALL %02x m%0d: operand %0d status %02x addr %04x (exp 03 at %04x)", opc, mode, k, seq_stat[idx+k], seq_addr[idx+k], ret));
      if (seq_type[idx+3] !== T_STW || seq_addr[idx+3] !== 16'h7fff || seq_type[idx+4] !== T_STW || seq_addr[idx+4] !== 16'h7ffe)
        fail($sformatf("int CALL %02x: push cycles", opc));
      if (seq_type[idx+5] !== T_M1 || seq_addr[idx+5] !== 16'h0123) fail($sformatf("int CALL %02x: ISR fetch at %04x", opc, seq_addr[idx+5]));
      if ({mem[16'h7fff], mem[16'h7ffe]} !== ret) fail($sformatf("int CALL %02x: stacked %02x%02x exp %04x", opc, mem[16'h7fff], mem[16'h7ffe], ret));
      if (n_inta_strobes - strobes0 != 3) fail($sformatf("int CALL %02x m%0d: %0d INTA strobes, expected 3", opc, mode, n_inta_strobes - strobes0));
      if (pc_o !== 16'h0124 || sp_o !== 16'h7ffe) fail($sformatf("int CALL %02x: pc %04x sp %04x", opc, pc_o, sp_o));
    end
  end
  cases++;
endtask
task automatic int_call_tests();
  int_call_one(8'hcd, 0);
  int_call_one(8'hcd, 1);
  int_call_one(8'hcd, 2);
  int_call_one(8'hdd, 0);                             // alias CALL
  int_tail = '{8'h00, 8'h00};
endtask

// ---- F. one-clock INT pulses (review item; INT sampling ASSUMPTION in the native ledger).
// Running: a pulse is recognized only if it is present at the clock where the instruction
// ends (manual p. 2-11: the request is latched in the last state of the instruction); other
// pulses are lost, which is why the ledger requires INT to be held until INTA. Halted: the
// processor samples INT in every halt state, so every pulse wakes it.
int pulse_hit = 0, pulse_lost = 0, pulse_halt_hit = 0;
task automatic int_pulse_tests();
  // F1: running NOP stream
  for (int s = 60; s < 124; s++) begin
    clear_mem(); load_setup();
    put(16'h0100, 8'hfb);
    for (int i = 1; i < 64; i++) put(16'h0100 + i, 8'h00);
    put(16'h0140, 8'h76); put(16'h0038, 8'h76);
    int_byte = 8'hff; reset_meas(16'hffff); seq_n = 0; do_reset(3);
    pulse_at = s;
    clks(400);
    pulse_at = -1;
    begin
      int idx = -1;
      for (int i = 0; i < seq_n; i++) if (seq_type[i] == T_INTA) idx = i;
      if (idx > 0) begin
        pulse_hit++;
        if (seq_type[idx-1] !== T_M1 || seq_addr[idx] !== seq_addr[idx-1] + 16'd1)
          fail($sformatf("pulse s%0d: INTA at %04x not at an instruction boundary", s, seq_addr[idx]));
        if (pc_o !== 16'h0039 || {mem[16'h7fff], mem[16'h7ffe]} !== seq_addr[idx]) fail($sformatf("pulse s%0d: RST 7 not taken", s));
      end else begin
        pulse_lost++;
        if (pc_o !== 16'h0141 || !wait_o) fail($sformatf("pulse s%0d: lost pulse disturbed the program (pc %04x)", s, pc_o));
      end
      cases++;
    end
  end
  if (pulse_hit == 0 || pulse_lost == 0) fail($sformatf("pulse sweep: hit %0d lost %0d, expected both", pulse_hit, pulse_lost));
  // F2: halted with INTE set: every one-clock pulse wakes the processor
  for (int s = 70; s < 110; s++) begin
    clear_mem(); load_setup();
    put(16'h0100, 8'hfb); put(16'h0101, 8'h76); put(16'h0038, 8'h76);
    int_byte = 8'hff; reset_meas(16'hffff); seq_n = 0; do_reset(3);
    pulse_at = s;
    clks(200);
    pulse_at = -1;
    if (n_inta_cycles != 1 || pc_o !== 16'h0039) fail($sformatf("halt pulse s%0d: inta %0d pc %04x", s, n_inta_cycles, pc_o));
    else pulse_halt_hit++;
    cases++;
  end
  $display("INT one-clock pulses: running %0d recognized, %0d lost of %0d offsets; halted %0d of 40 woke",
      pulse_hit, pulse_lost, pulse_hit + pulse_lost, pulse_halt_hit);
endtask

task automatic run_directed();
  xthl_order_tests();
  stall_tests();
  prog_tests();
  hold_tests();
  halt_tests();
  int_sweep();
  int_call_tests();
  int_pulse_tests();
  reset_tests();
  stop_drivers();
endtask
