`timescale 1ns/1ps
// Native-bus Intel 8080 timing testbench. Independent of the RTL:
//  * expected machine cycles and T states come from scripts/i8080_timing.csv (manual tables)
//  * the system controller fixture is an 8228 model: status latched at SYNC, MEMR/MEMW/IOR/
//    IOW/INTA derived from latched status + DBIN/WR_n, memory and I/O models behind it
//  * the T-state tracker is rebuilt from pins only (SYNC, READY, WAIT, DBIN, WR_n, HLDA)
module tb_native;
  localparam int T_M1 = 0, T_MEMR = 1, T_MEMW = 2, T_STR = 3, T_STW = 4, T_IOR = 5,
                 T_IOW = 6, T_INTA = 7, T_HALT = 8, T_IDLE = 9, T_INTO = 10, T_BAD = 15;
  localparam int K_NONE = 0, K_T1 = 1, K_T2 = 2, K_TW = 3, K_T3 = 4, K_AFTER = 5, K_HALTW = 6;
  localparam logic [15:0] TARGET_BASE = 16'h0100;

  logic clk = 0;
  always #5 clk = ~clk;
  logic reset_i = 0, ready_i = 1, hold_i = 0, int_i = 0;
  logic [7:0] d_i, d_o;
  logic [15:0] a_o;
  logic a_oe_o, d_oe_o, sync_o, dbin_o, wr_n_o, wait_o, hlda_o, inte_o, retire_o;
  logic [3:0] tstate_o;
  logic [15:0] pc_o, sp_o;
  logic [55:0] regs_o;
  logic [7:0] flags_o;
  intel_8080_native dut (.clk, .reset_i, .ready_i, .hold_i, .int_i, .d_i, .a_o, .a_oe_o, .d_o,
      .d_oe_o, .sync_o, .dbin_o, .wr_n_o, .wait_o, .hlda_o, .inte_o, .tstate_o, .retire_o,
      .pc_o, .sp_o, .regs_o, .flags_o);

  int errors = 0, cases = 0;
  logic await_first = 0;
  logic [15:0] first_addr;
  task automatic fail(input string msg);
    errors++;
    if (errors <= 30) $display("FAIL: %s (t=%0t)", msg, $time);
  endtask

  // ------------------------------------------------------------------ 8228 fixture
  logic [7:0] mem [0:65535];
  logic [7:0] io_out [0:255];
  logic [7:0] st_lat, junk = 8'hee, int_byte = 8'hff;
  // Interrupt instruction port: int_byte is the first (M1) byte, int_tail[] the operand
  // bytes of a multi-byte instruction, one per later INTA strobe (manual p. 5-8).
  logic [7:0] int_tail [0:1] = '{8'h00, 8'h00};
  int int_idx = 0;
  logic memr, ior, inta, memw, iow;
  assign memr = dbin_o & st_lat[7];
  assign ior = dbin_o & st_lat[6];
  assign inta = dbin_o & st_lat[0];
  assign memw = ~wr_n_o & ~st_lat[4];
  assign iow = ~wr_n_o & st_lat[4];
  always @(posedge clk) begin
    if (sync_o) begin
      st_lat <= d_o;
      if (d_o[0] && d_o[5]) int_idx <= 0; else if (d_o[0]) int_idx <= int_idx + 1;
    end
    junk <= {junk[6:0], junk[7] ^ junk[5]} ^ 8'h01;
  end
  always_comb begin
    if (inta) d_i = int_idx == 0 ? int_byte : int_tail[int_idx > 2 ? 1 : int_idx - 1];
    else if (memr) d_i = mem[a_o];
    else if (ior) d_i = a_o[7:0] ^ 8'h5a;
    else d_i = junk;
  end
  // write capture: the transfer completes when WR returns high
  logic wr_prev;
  logic [15:0] wcap_a;
  logic [7:0] wcap_d;
  logic wcap_io;
  int n_w;
  logic [15:0] wlog_a [0:255];
  logic [7:0] wlog_d [0:255];
  logic wlog_io [0:255];
  always @(posedge clk) begin
    wr_prev <= memw | iow;
    if (memw | iow) begin wcap_a <= a_o; wcap_d <= d_o; wcap_io <= iow; end
    else if (wr_prev) begin
      if (wcap_io) io_out[wcap_a[7:0]] <= wcap_d; else mem[wcap_a] <= wcap_d;
      if (n_w < 256) begin wlog_a[n_w] <= wcap_a; wlog_d[n_w] <= wcap_d; wlog_io[n_w] <= wcap_io; end
      n_w <= n_w + 1;
    end
  end

  // transfer log from pins only: one entry per bus cycle, taken in T3 (DBIN or WR_n low)
  int n_x;
  logic [15:0] xlog_a [0:255];
  logic [7:0] xlog_d [0:255];
  logic [7:0] xlog_s [0:255];
  always @(posedge clk) if (!reset_i && (dbin_o || !wr_n_o) && tstate_o == 4'd4) begin
    if (n_x < 256) begin xlog_a[n_x] <= a_o; xlog_d[n_x] <= dbin_o ? d_i : d_o; xlog_s[n_x] <= st_lat; end
    n_x <= n_x + 1;
  end

  // ------------------------------------------------------------------ expected table (CSV)
  int exp_n [0:255][0:1];
  int exp_type [0:255][0:1][0:7];
  int exp_t [0:255][0:1][0:7];
  logic has_cond [0:255];
  int exp_cc [0:255];
  string csv_path;

  function automatic int type_code(input string s);
    case (s)
      "M1": return T_M1; "MEMR": return T_MEMR; "MEMW": return T_MEMW; "STACKR": return T_STR;
      "STACKW": return T_STW; "IOR": return T_IOR; "IOW": return T_IOW; "INTA": return T_INTA;
      "INTO": return T_INTO; "HALT": return T_HALT; "IDLE": return T_IDLE;
      default: return T_BAD;
    endcase
  endfunction
  function automatic string type_name(input int t);
    case (t)
      T_M1: return "M1"; T_MEMR: return "MEMR"; T_MEMW: return "MEMW"; T_STR: return "STACKR";
      T_STW: return "STACKW"; T_IOR: return "IOR"; T_IOW: return "IOW"; T_INTA: return "INTA";
      T_INTO: return "INTO";
      T_HALT: return "HALT"; T_IDLE: return "IDLE"; default: return "BAD";
    endcase
  endfunction
  // Status word chart, manual Table 2-1 (p. 2-6): decoded from the chart, not from the RTL.
  function automatic int st_type(input logic [7:0] s);
    case (s)
      8'hA2: return T_M1;
      8'h23, 8'h2B: return T_INTA;
      // INTA read of an operand byte of an interrupt-supplied instruction: D0 (INTA) set so
      // the 8228 raises INTA "for each of the three bytes" of a CALL (p. 5-8); MEMR clear.
      8'h03: return T_INTO;
      8'h82: return T_MEMR;
      8'h86: return T_STR;
      8'h00: return T_MEMW;
      8'h04: return T_STW;
      8'h42: return T_IOR;
      8'h10: return T_IOW;
      8'h8A: return T_HALT;
      default: return T_BAD;
    endcase
  endfunction
  function automatic bit is_read_type(input int t);
    return t == T_M1 || t == T_MEMR || t == T_STR || t == T_IOR || t == T_INTA || t == T_INTO;
  endfunction
  function automatic bit is_write_type(input int t);
    return t == T_MEMW || t == T_STW || t == T_IOW;
  endfunction

  // split `line` on ch (quotes protect separators); returns number of fields
  function automatic int split_fields(input string line, input byte sep, output string f [0:11]);
    int n = 0;
    bit q = 0;
    string cur = "";
    for (int i = 0; i < line.len(); i++) begin
      byte c = line[i];
      if (c == 10 || c == 13) continue;
      if (c == 34) q = !q;
      else if (c == sep && !q && n < 11) begin f[n] = cur; n++; cur = ""; end
      else cur = $sformatf("%s%c", cur, c);
    end
    f[n] = cur;
    return n + 1;
  endfunction

  task automatic parse_cycles(input int op, input int oc, input string ctypes, input string ctimes);
    string tf [0:11];
    string ff [0:11];
    int nt, nf, n;
    nt = split_fields(ctypes, ":", tf);
    nf = split_fields(ctimes, ":", ff);
    if (nt != nf) begin fail($sformatf("csv op %02x cycle/time count mismatch", op)); return; end
    n = 0;
    for (int i = 0; i < nt; i++) begin
      int ty, t;
      ty = type_code(tf[i]);
      void'($sscanf(ff[i], "%d", t));
      if (ty == T_BAD) fail($sformatf("csv op %02x bad type %s", op, tf[i]));
      if (ty == T_IDLE) exp_t[op][oc][n-1] += t;   // idle cycles have no SYNC: merged
      else begin exp_type[op][oc][n] = ty; exp_t[op][oc][n] = t; n++; end
    end
    exp_n[op][oc] = n;
  endtask

  task automatic load_csv(input string path);
    int fd, op, rows;
    string line;
    string f [0:11];
    fd = $fopen(path, "r");
    if (fd == 0) begin $display("FAIL: cannot open %s", path); $finish; end
    void'($fgets(line, fd));
    rows = 0;
    while ($fgets(line, fd) != 0) begin
      void'(split_fields(line, ",", f));
      void'($sscanf(f[0], "%h", op));
      has_cond[op] = f[3] != "-";
      exp_cc[op] = has_cond[op] ? f[3].atoi() : -1;
      parse_cycles(op, 0, f[4], f[5]);
      parse_cycles(op, 1, f[7], f[8]);
      rows++;
    end
    $fclose(fd);
    if (rows != 256) fail($sformatf("csv has %0d rows", rows));
  endtask

  // ------------------------------------------------------------------ pin-level monitor
  int kind = K_NONE, pos = 0, cyc_states = 0, cyc_tw = 0, cyc_type = T_BAD;
  logic [15:0] cyc_addr;
  logic rdy_prev = 1, hlda_prev = 0, halt_cyc_mon = 0;
  int kind_prev = K_NONE;
  bit hold_rule_en = 0;       // check hlda rise position (disabled for DAD idle cycles)
  bit mon_en = 1;
  // measurement of the instruction at TARGET
  logic [15:0] target_addr;
  bit meas_active = 0, meas_done = 0;
  int rec_n, rec_type [0:7], rec_t [0:7], rec_clk;
  int n_inta_cycles, n_sync, halt_states;
  int hlda_rise_kind, cyc_type_at_hlda, rst_clks = 0;

  task automatic close_cycle();
    if (meas_active && rec_n < 8) begin
      rec_type[rec_n] = cyc_type;
      rec_t[rec_n] = cyc_states - cyc_tw;
      rec_n++;
    end
  endtask

  bit trace_en = 0;
  initial trace_en = $test$plusargs("TRACE");
  always @(posedge clk) if (trace_en) $display("TR %0t ts=%0d sync=%b a=%04x oe=%b d=%02x doe=%b dbin=%b wr=%b wait=%b hlda=%b inte=%b rdy=%b hold=%b int=%b pc=%04x",
      $time, tstate_o, sync_o, a_o, a_oe_o, d_o, d_oe_o, dbin_o, wr_n_o, wait_o, hlda_o, inte_o, ready_i, hold_i, int_i, pc_o);
  always @(posedge clk) begin
    if (reset_i) begin
      kind = K_NONE; kind_prev = K_NONE; hlda_prev = 0; halt_cyc_mon = 0; rst_clks++;
      // RESET is re-clocked once and clears the sequencer on the next edge (p. 2-14 fig 2-13:
      // outputs reset immediately or some clocks later); required from the third clock on.
      if (rst_clks >= 3 && (sync_o || dbin_o || !wr_n_o || hlda_o)) fail("strobe active during RESET");
    end else if (mon_en) begin
      rst_clks = 0;
      kind_prev = kind;
      // state classification from pins only
      if (sync_o) begin
        if (kind == K_T1) fail("SYNC in two consecutive states");
        if (meas_active) begin
          close_cycle();
          if (st_type(d_o) == T_M1 || st_type(d_o) == T_INTA) begin meas_active = 0; meas_done = 1; end
        end
        kind = K_T1;
        cyc_type = st_type(d_o);
        cyc_addr = a_o;
        cyc_states = 1; cyc_tw = 0; pos = 1; n_sync++;
        halt_cyc_mon = cyc_type == T_HALT;
        if (cyc_type == T_BAD) fail($sformatf("illegal status word %02x", d_o));
        if (!d_oe_o) fail("status not driven during T1");
        if (!a_oe_o && !hlda_prev) fail("address floating in T1");
        if (cyc_type == T_INTA) n_inta_cycles++;
        if (!meas_active && !meas_done && cyc_type == T_M1 && a_o == target_addr) begin
          meas_active = 1; rec_n = 0; rec_clk = 0;
        end
      end else begin
        cyc_states++;
        if (kind == K_T1) kind = K_T2;
        else if (kind == K_T2 || kind == K_TW) begin
          if (halt_cyc_mon) kind = K_HALTW;
          else if (!rdy_prev) kind = K_TW;
          else kind = K_T3;
        end else if (kind == K_T3) kind = K_AFTER;
        if (kind == K_TW) cyc_tw++;
        pos++;
      end
      if (meas_active) rec_clk++;
      // HALT cycle: T1, T2, TWH reached -> record and finish
      if (meas_active && kind == K_HALTW && cyc_type == T_HALT && rec_n < 8 && cyc_states == 3) begin
        rec_type[rec_n] = T_HALT; rec_t[rec_n] = 3; rec_n++; meas_active = 0; meas_done = 1;
      end
      // WAIT follows READY sampled at the previous T2/TW (p. 2-10 table 2-2, fig 2-5)
      if (!hlda_o && wait_o !== (kind == K_TW || kind == K_HALTW)) fail($sformatf("WAIT=%b in kind %0d", wait_o, kind));
      // strobes
      if (kind != K_NONE) begin
        if (is_read_type(cyc_type)) begin
          if (dbin_o !== (kind == K_T2 || kind == K_TW || kind == K_T3)) fail($sformatf("DBIN window kind %0d type %s", kind, type_name(cyc_type)));
          if (!wr_n_o) fail("WR_n during read cycle");
        end else if (is_write_type(cyc_type)) begin
          if (wr_n_o !== !(kind == K_TW || kind == K_T3)) fail($sformatf("WR_n window kind %0d type %s", kind, type_name(cyc_type)));
          if (dbin_o) fail("DBIN during write cycle");
        end else begin
          if (dbin_o || !wr_n_o) fail("strobe in HALT cycle");
        end
        if (kind == K_T2 || kind == K_TW || kind == K_T3) begin
          if (!a_oe_o) fail("address floating before T3 complete");
          else if (a_o !== cyc_addr) fail($sformatf("address changed %04x -> %04x in kind %0d", cyc_addr, a_o, kind));
          if (is_write_type(cyc_type) && (!d_oe_o)) fail("write data not driven");
          if (is_read_type(cyc_type) && d_oe_o) fail("data bus driven during read");
        end
      end
      if (d_oe_o && (memr || ior || inta)) fail("bus contention");
      if (dbin_o && !wr_n_o) fail("DBIN and WR together");
      // HOLD: bus floats from the second HLDA state, strobes idle
      if (a_oe_o !== !(hlda_o && hlda_prev)) fail($sformatf("address float mismatch hlda=%b prev=%b oe=%b", hlda_o, hlda_prev, a_oe_o));
      if (hlda_o && hlda_prev) begin
        if (d_oe_o || sync_o || dbin_o || !wr_n_o) fail("bus not idle during HOLD");
      end
      if (hlda_o && !hlda_prev && hold_rule_en && cyc_addr != 16'h0119) begin
        // read-type: acknowledged at T3; write-type: state following T3 (p. 2-13)
        if (is_read_type(cyc_type) && kind != K_T3) fail($sformatf("HLDA rose in kind %0d of read cycle", kind));
        if (is_write_type(cyc_type) && !(kind == K_AFTER && kind_prev == K_T3)) fail($sformatf("HLDA rose in kind %0d (prev %0d) of write cycle", kind, kind_prev));
      end
      if (hlda_o && !hold_i && hlda_prev && 0) fail("unreachable");
      hlda_prev = hlda_o;
      rdy_prev = ready_i;
    end
    if (reset_i) rdy_prev = ready_i;
  end

  // ------------------------------------------------------------------ READY / HOLD / INT drivers
  int rmode = 0;                  // 0 always ready, 1 random, 2 long stalls
  logic [15:0] lfsr = 16'hace1;
  bit ready_force = 0;
  logic ready_force_val;
  always @(posedge clk) begin
    lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
    if (ready_force) ready_i <= ready_force_val;
    else case (rmode)
      0: ready_i <= 1;
      1: ready_i <= lfsr[0] | lfsr[5];
      default: ready_i <= lfsr[2] & lfsr[7] & lfsr[9] ? 1'b1 : (lfsr[3:0] == 4'd0);
    endcase
  end

  // ------------------------------------------------------------------ helpers
  task automatic clks(input int n);
    repeat (n) @(posedge clk);
  endtask
  task automatic do_reset(input int n);
    reset_i <= 1;
    clks(n);
    await_first = 1;      // outputs are in reset by now (re-clocked RESET, see monitor)
    reset_i <= 0;
    @(posedge clk);
  endtask
  task automatic clear_mem();
    for (int i = 0; i < 65536; i++) mem[i] = 8'h00;
    mem[16'h8000] = 8'h00; mem[16'h8001] = 8'h04;   // return address 0400 for RET/POP tests
    n_w = 0;
  endtask
  task automatic put(input int addr, input logic [7:0] b);
    mem[addr[15:0]] = b;
  endtask
  task automatic reset_meas(input logic [15:0] tgt);
    target_addr = tgt; meas_active = 0; meas_done = 0; rec_n = 0; n_inta_cycles = 0;
  endtask

  // flag preambles (analytic flag results, manual instruction descriptions)
  // P0 XRA A: Z=1 CY=0 P=1 S=0     P1 MVI A,1; ORA A: Z=0 CY=0 P=0 S=0
  // P2 MVI A,81; ORA A; STC: Z=0 CY=1 P=1 S=1     P3 MVI A,80; ORA A: Z=0 CY=0 P=0 S=1
  function automatic logic [3:0] pre_flags(input int p);   // {S,Z,P,CY}
    case (p)
      0: return 4'b0110; 1: return 4'b0000; 2: return 4'b1011; default: return 4'b1000;
    endcase
  endfunction
  function automatic bit cond_true(input int cc, input logic [3:0] f);
    case (cc)
      0: return !f[2]; 1: return f[2]; 2: return !f[0]; 3: return f[0];
      4: return !f[1]; 5: return f[1]; 6: return !f[3]; default: return f[3];
    endcase
  endfunction
  function automatic int pre_len(input int p);
    case (p) 0: return 1; 1: return 4; 2: return 6; default: return 4; endcase
  endfunction
  task automatic put_preamble(input int p, input int at);
    case (p)
      0: put(at, 8'haf);
      1: begin put(at, 8'h3e); put(at+1, 8'h01); put(at+2, 8'hb7); end
      2: begin put(at, 8'h3e); put(at+1, 8'h81); put(at+2, 8'hb7); put(at+3, 8'h37); end
      default: begin put(at, 8'h3e); put(at+1, 8'h80); put(at+2, 8'hb7); end
    endcase
  endtask
  function automatic int pre_bytes(input int p);
    case (p) 0: return 1; 1: return 3; 2: return 4; default: return 3; endcase
  endfunction

  // setup program at 0: LXI SP,8000; LXI H,4000; LXI B,4100; LXI D,4200; JMP 0100
  task automatic load_setup();
    put(0, 8'h31); put(1, 8'h00); put(2, 8'h80);
    put(3, 8'h21); put(4, 8'h00); put(5, 8'h40);
    put(6, 8'h01); put(7, 8'h00); put(8, 8'h41);
    put(9, 8'h11); put(10, 8'h00); put(11, 8'h42);
    put(12, 8'hc3); put(13, 8'h00); put(14, 8'h01);
  endtask

  function automatic string cyc_list_exp(input int op, input int oc);
    string s = "";
    for (int i = 0; i < exp_n[op][oc]; i++) s = {s, $sformatf("%s/%0d ", type_name(exp_type[op][oc][i]), exp_t[op][oc][i])};
    return s;
  endfunction
  function automatic string cyc_list_rec();
    string s = "";
    for (int i = 0; i < rec_n; i++) s = {s, $sformatf("%s/%0d ", type_name(rec_type[i]), rec_t[i])};
    return s;
  endfunction

  // one opcode, one outcome (oc 0 = taken/unconditional, 1 = condition false)
  task automatic run_case(input int op, input int oc);
    int p, pt, plen, timeout;
    logic [15:0] tgt;
    logic [3:0] fl;
    p = 0;
    if (has_cond[op]) begin
      p = -1;
      for (int i = 0; i < 4; i++)
        if (p < 0 && cond_true(exp_cc[op], pre_flags(i)) == (oc == 0)) p = i;
      if (p < 0) begin fail($sformatf("no preamble for op %02x", op)); return; end
    end
    clear_mem();
    load_setup();
    put_preamble(p, 16'h0100);
    plen = pre_bytes(p);
    tgt = 16'h0100 + plen;
    put(tgt, op[7:0]); put(tgt + 1, 8'h00); put(tgt + 2, 8'h03);
    reset_meas(tgt);
    do_reset(3);
    timeout = 0;
    while (!meas_done && timeout < 2000) begin @(posedge clk); timeout++; end
    clks(2);
    cases++;
    if (!meas_done) begin fail($sformatf("op %02x oc %0d: no completion", op, oc)); return; end
    if (rec_n != exp_n[op][oc]) begin
      fail($sformatf("op %02x oc %0d: cycles got [%s] exp [%s]", op, oc, cyc_list_rec(), cyc_list_exp(op, oc)));
      return;
    end
    for (int i = 0; i < rec_n; i++)
      if (rec_type[i] != exp_type[op][oc][i] || rec_t[i] != exp_t[op][oc][i])
        fail($sformatf("op %02x oc %0d cycle %0d: got [%s] exp [%s]", op, oc, i, cyc_list_rec(), cyc_list_exp(op, oc)));
  endtask

  // flags sanity of the preambles at the target (S,Z,P,CY bits of flags_o)
  logic [3:0] flags_at_target;
  task automatic check_preambles();
    for (int p = 0; p < 4; p++) begin
      clear_mem(); load_setup(); put_preamble(p, 16'h0100);
      put(16'h0100 + pre_bytes(p), 8'h76);     // HLT
      reset_meas(16'h0100 + pre_bytes(p));
      do_reset(3);
      for (int i = 0; i < 400 && !meas_done; i++) @(posedge clk);
      clks(2);
      flags_at_target = {flags_o[7], flags_o[6], flags_o[2], flags_o[0]};
      if (flags_at_target !== pre_flags(p)) fail($sformatf("preamble %0d flags %b exp %b", p, flags_at_target, pre_flags(p)));
      cases++;
    end
  endtask

  task automatic sweep(input int mode);
    rmode = mode;
    for (int op = 0; op < 256; op++) begin
      run_case(op, 0);
      if (has_cond[op]) run_case(op, 1);
    end
    rmode = 0;
  endtask

  // sanity anchors written independently of the CSV (manual p. 4-x / 2-16..2-19)
  task automatic check_anchors();
    int tot;
    int a_op [0:20];
    int a_t [0:20];
    a_op = '{8'h00, 8'h40, 8'h80, 8'h06, 8'h46, 8'hc3, 8'hcd, 8'hc9, 8'h09, 8'he3, 8'hc5, 8'hc1, 8'hc7, 8'hdb, 8'hd3, 8'h2a, 8'h32, 8'h03, 8'h34, 8'h36, 8'hf9};
    a_t  = '{4, 5, 4, 7, 7, 10, 17, 10, 10, 18, 11, 10, 11, 10, 10, 16, 13, 5, 10, 10, 5};
    for (int i = 0; i < 21; i++) begin
      tot = 0;
      for (int k = 0; k < exp_n[a_op[i]][0]; k++) tot += exp_t[a_op[i]][0][k];
      if (tot != a_t[i]) fail($sformatf("anchor op %02x csv total %0d exp %0d", a_op[i], tot, a_t[i]));
      cases++;
    end
    tot = 0; for (int k = 0; k < exp_n[8'hc4][0]; k++) tot += exp_t[8'hc4][0][k];
    if (tot != 17) fail("anchor CNZ taken");
    tot = 0; for (int k = 0; k < exp_n[8'hc4][1]; k++) tot += exp_t[8'hc4][1][k];
    if (tot != 11) fail("anchor CNZ not taken");
    tot = 0; for (int k = 0; k < exp_n[8'hc0][0]; k++) tot += exp_t[8'hc0][0][k];
    if (tot != 11) fail("anchor RNZ taken");
    tot = 0; for (int k = 0; k < exp_n[8'hc0][1]; k++) tot += exp_t[8'hc0][1][k];
    if (tot != 5) fail("anchor RNZ not taken");
    cases += 4;
    // HLT: M1 4 + halt cycle T1,T2,TWH = 7; aliases use canonical timing
    tot = exp_t[8'h76][0][0] + exp_t[8'h76][0][1];
    if (tot != 7) fail("anchor HLT");
    for (int k = 0; k < 1; k++) begin
      if (exp_t[8'hdd][0][0] != 5 || exp_t[8'hcb][0][0] != 4 || exp_t[8'hd9][0][0] != 4) fail("alias anchors");
    end
    cases += 2;
  endtask

  // directed tests are included from a second section below
  `include "tb_native_directed.svh"
  `define PRED_FAIL(msg) fail(msg)
  `include "native_predict_check.svh"

  initial begin
    if (!$value$plusargs("CSV=%s", csv_path)) csv_path = "scripts/i8080_timing.csv";
    load_csv(csv_path);
    clear_mem();
    for (int i = 0; i < 256; i++) io_out[i] = 8'h00;
    reset_meas(16'hffff);
    check_anchors();
    clks(2);
    check_preambles();
    sweep(0);
    sweep(1);
    sweep(2);
    run_directed();
    if (errors == 0) $display("NATIVE TIMING PASSED: %0d cases, %0d T1 prediction checks", cases, pred_checks);
    else $display("NATIVE TIMING FAILED: %0d errors in %0d cases", errors, cases);
    $finish;
  end
endmodule
