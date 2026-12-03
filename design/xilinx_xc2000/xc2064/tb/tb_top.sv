// XC2064 testbench. One scenario per run, selected with +TEST=<name>:
//   load      configure dut0 in +MODE (0 slave, 1 master serial, 2 master low,
//             3 master high, 4 peripheral) from +BITS; check the start-up timing
//             against the length count; write +DUMP
//   startup_lc stop after exactly LC clocks (DONE must stay Low), then clock LC+1/2/3
//   daisy     dut0 (+MODE) leads, dut1 (slave) follows on DOUT; +DUMP, +DUMP2
//   abort     slave load interrupted by RESET, then reloaded; +DUMP
//   reprog    load +BITS, check 1/2-clk glitch ignored and 4-clk DONE/PROG Low accepted, load +BITS2; +DUMP
//   badstream +BITS lacks a frame: DONE must not rise within LC+200 clocks
//   pwrdwn    load +BITS, then exercise PWRDWN and RESET after configuration
//   vectors   load +BITS, apply +STIM to the fabric ports, write +OUT
// Prints "TEST PASSED" or "TEST FAILED" and the error count.

`timescale 1ns/1ps

module tb_top;
  import xc2064_pkg::*;

  localparam int MAXBITS = 32768;

  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic por_n = 1'b0;

  // ---------------------------------------------------------------- devices
  logic [68:1] out0, oe0, pu0, out1, oe1, pu1, pad0, pad1;
  logic [68:1] ext_val, ext_en;           // testbench drivers for dut0
  logic [NUM_CLB-1:0] clb_a, clb_b, clb_c, clb_d, clb_k, x0, y0, q0, x1, y1, q1;
  logic [NUM_IOB-1:0] iob_o, iob_ts, iob_i0, iob_i1;
  logic [3:0] io_clk;
  logic op0, op1, gsr0, gts0, gsr1, gts1, full0, full1;
  logic [2:0] mode0, mode1;
  logic [23:0] len0, cnt0, len1, cnt1;
  logic [CFG_BITS-1:0] cfg0, cfg1;
  logic [NUM_CLB*CLB_CFG_W-1:0] clbc0, clbc1;
  logic [NUM_IOB*IOB_CFG_W-1:0] iobc0, iobc1;
  glb_cfg_t glb0, glb1;
  logic dut1_reset_n = 1'b0;

`ifdef XC2064_FULL_CHIP
  `define CFG0 dut0.u_blocks.u_config
  // Complete chip: the interconnect drives the block pins; status signals are observed.
  logic settled0;
  xc2064 #(.POR_CYCLES(32), .MASTER_POR_MULT(4), .MASTER_CCLK_DIV(4)) dut0 (
    .clk, .por_n, .pad_in(pad0), .pad_out(out0), .pad_oe(oe0), .pad_pullup(pu0),
    .operating(op0), .route_settled(settled0), .clb_x(x0), .clb_y(y0), .clb_q(q0),
    .iob_i(iob_i0), .cfg(cfg0));
  assign mode0 = dut0.u_blocks.cfg_mode;
  assign full0 = dut0.u_blocks.cfg_mem_full;
  assign len0  = dut0.u_blocks.cfg_length;
  assign cnt0  = dut0.u_blocks.cfg_count;
  assign gsr0  = dut0.u_blocks.gsr;
  assign gts0  = dut0.u_blocks.gts;
  assign clbc0 = dut0.u_blocks.clb_cfg;
  assign iobc0 = dut0.u_blocks.iob_cfg;
  assign glb0  = dut0.u_blocks.glb_cfg;
`else
  `define CFG0 dut0.u_config
  xc2064_blocks #(.POR_CYCLES(32), .MASTER_POR_MULT(4), .MASTER_CCLK_DIV(4)) dut0 (
    .clk, .por_n, .route_settled(1'b1), .pad_in(pad0), .pad_out(out0), .pad_oe(oe0), .pad_pullup(pu0),
    .clb_a, .clb_b, .clb_c, .clb_d, .clb_k, .clb_x(x0), .clb_y(y0), .clb_q(q0),
    .iob_o, .iob_ts, .iob_i(iob_i0), .io_clk,
    .operating(op0), .cfg_clearing(), .cfg_mode(mode0), .cfg_mem_full(full0), .cfg_length(len0),
    .cfg_count(cnt0), .gsr(gsr0), .gts(gts0), .pd(), .cfg(cfg0), .clb_cfg(clbc0),
    .iob_cfg(iobc0), .glb_cfg(glb0));
`endif

  xc2064_blocks #(.POR_CYCLES(32), .MASTER_POR_MULT(4), .MASTER_CCLK_DIV(4)) dut1 (
    .clk, .por_n, .route_settled(1'b1), .pad_in(pad1), .pad_out(out1), .pad_oe(oe1), .pad_pullup(pu1),
    .clb_a, .clb_b, .clb_c, .clb_d, .clb_k, .clb_x(x1), .clb_y(y1), .clb_q(q1),
    .iob_o, .iob_ts, .iob_i(iob_i1), .io_clk,
    .operating(op1), .cfg_clearing(), .cfg_mode(mode1), .cfg_mem_full(full1), .cfg_length(len1),
    .cfg_count(cnt1), .gsr(gsr1), .gts(gts1), .pd(), .cfg(cfg1), .clb_cfg(clbc1),
    .iob_cfg(iobc1), .glb_cfg(glb1));

  // Pin resolution. Undriven pins read High (internal or board pull-ups). DONE/PROG is
  // open drain: Low if any device or the testbench pulls it Low.
  always_comb begin
    for (int p = 1; p <= 68; p++) begin
      pad0[p] = oe0[p] ? out0[p] : (ext_en[p] ? ext_val[p] : 1'b1);
      pad1[p] = oe1[p] ? out1[p] : 1'b1;
    end
    pad0[45] = !(oe0[45] || (ext_en[45] && !ext_val[45]));
    // dut1: slave mode, CCLK shared with dut0, DIN from dut0 DOUT.
    pad1[25] = 1'b1; pad1[26] = 1'b1; pad1[27] = 1'b1;
    pad1[44] = dut1_reset_n;
    pad1[60] = pad0[60];
    pad1[58] = pad0[59];
    pad1[45] = !oe1[45];
  end

  // ---------------------------------------------------------------- bookkeeping
  int errors = 0;
  string test_name;
  int mode_sel = 0;
  logic bits [MAXBITS];
  int nbits = 0;
  int edges = 0;          // configuration clocks seen at the pin (writes in peripheral)
  int ev_gsr = -1, ev_gts = -1, ev_done = -1;
  logic prev_cclk_m = 1'b0;
  logic prev_gsr = 1'b1, prev_gts = 1'b1, prev_done = 1'b0;

  task automatic fail(input string msg);
    errors++;
    $display("ERROR: %s", msg);
  endtask

  task automatic read_bits(input string path);
    int fd, ch;
    nbits = 0;
    fd = $fopen(path, "r");
    if (fd == 0) begin
      fail({"cannot open ", path});
      return;
    end
    while (1) begin
      ch = $fgetc(fd);
      if (ch < 0) break;
      if (ch == "0" || ch == "1") begin
        bits[nbits] = (ch == "1");
        nbits++;
      end
    end
    $fclose(fd);
  endtask

  function automatic int stream_length();
    int v = 0;
    for (int n = 12; n < 36; n++) v = (v << 1) | int'(bits[n]);
    return v;
  endfunction

  // Edge counting on the CCLK pin (slave and master modes).
  // The last master-mode CCLK rise coincides with the change to the operating state.
  always @(posedge pad0[60])
    if ((`CFG0.state == 3'd3 || `CFG0.state == 3'd4) && mode_sel != 4) edges++;

  // Event sampling half a clock after each model update.
  always @(negedge clk) begin
    if (prev_gsr && !gsr0 && ev_gsr < 0) ev_gsr = edges;
    if (prev_gts && !gts0 && ev_gts < 0) ev_gts = edges;
    if (!prev_done && pad0[45] && ev_done < 0) ev_done = edges;
    prev_gsr = gsr0;
    prev_gts = gts0;
    prev_done = pad0[45];
  end

  task automatic clear_events();
    edges = 0;
    ev_gsr = -1;
    ev_gts = -1;
    ev_done = -1;
  endtask

  task automatic set_mode(input int m);
    logic [2:0] mpins;   // {M2, M1, M0}
    case (m)
      1: mpins = MODE_MASTER_SERIAL;
      2: mpins = MODE_MASTER_LOW;
      3: mpins = MODE_MASTER_HIGH;
      4: mpins = MODE_PERIPHERAL;
      default: mpins = MODE_SLAVE;
    endcase
    ext_en[25] = 1'b1; ext_val[25] = mpins[1];
    ext_en[26] = 1'b1; ext_val[26] = mpins[0];
    ext_en[27] = 1'b1; ext_val[27] = mpins[2];
  endtask

  task automatic wait_config_state();
    int guard = 0;
    while (`CFG0.state != 3'd3 && guard < 200000) begin
      @(posedge clk);
      guard++;
    end
    if (guard >= 200000) fail("device never entered the configuration state");
    // Release the mode pins (M2 is a user I/O after configuration).
    ext_en[27] = 1'b0;
  endtask

  // ---------------------------------------------------------------- loaders
  task automatic slave_bit(input logic b);
    ext_en[60] = 1'b1;
    ext_val[60] = 1'b0;
    ext_en[58] = 1'b1;
    ext_val[58] = b;
    repeat (4) @(posedge clk);
    ext_val[60] = 1'b1;
    repeat (4) @(posedge clk);
  endtask

  task automatic periph_bit(input logic b);
    ext_en[58] = 1'b1; ext_val[58] = b;
    ext_en[50] = 1'b1; ext_val[50] = 1'b0;     // CS0
    ext_en[51] = 1'b1; ext_val[51] = 1'b0;     // CS1
    ext_en[54] = 1'b1; ext_val[54] = 1'b1;     // CS2
    ext_en[56] = 1'b1; ext_val[56] = 1'b0;     // WRT asserted
    repeat (4) @(posedge clk);
    ext_val[56] = 1'b1;                        // removal clocks the bit in
    edges++;
    repeat (8) @(posedge clk);
  endtask

  // Byte image for the parallel master modes: byte n holds stream bits 8n..8n+7, LSB first.
  function automatic logic [7:0] prom_byte(input int n);
    logic [7:0] v = 8'hFF;
    for (int k = 0; k < 8; k++)
      if (n * 8 + k < nbits) v[k] = bits[n * 8 + k];
    return v;
  endfunction

  task automatic load(input int m, input int extra);
    int i, guard;
    int total = nbits + extra;
    if (m == 0) begin
      for (i = 0; i < total; i++) slave_bit(i < nbits ? bits[i] : 1'b1);
    end else if (m == 4) begin
      for (i = 0; i < total; i++) begin
        if (op0) break;
        periph_bit(i < nbits ? bits[i] : 1'b1);
      end
    end else if (m == 1) begin
      // Serial PROM: present bit i, advance after each rising CCLK from the device.
      i = 0;
      ext_en[58] = 1'b1;
      ext_val[58] = bits[0];
      guard = 0;
      while (!op0 && guard < 4000000) begin
        @(posedge clk);
        guard++;
        if (oe0[60] && out0[60] && !prev_cclk_m) begin
          i++;
          ext_val[58] = (i < nbits) ? bits[i] : 1'b1;
        end
        prev_cclk_m = oe0[60] && out0[60];
      end
    end else begin
      // Parallel PROM on D7..D0, addressed by A15..A0.
      guard = 0;
      while (!op0 && guard < 4000000) begin
        logic [15:0] a;
        logic [7:0] dv;
        int idx;
        @(posedge clk);
        guard++;
        a = {out0[65], out0[67], out0[2], out0[4], out0[6], out0[8], out0[9], out0[7],
             out0[5], out0[3], out0[68], out0[66], out0[64], out0[63], out0[62], out0[61]};
        idx = (m == 2) ? int'(a) : int'(16'hFFFF - a);
        dv = prom_byte(idx);
        ext_en[41] = 1'b1; ext_val[41] = dv[7];
        ext_en[42] = 1'b1; ext_val[42] = dv[6];
        ext_en[48] = 1'b1; ext_val[48] = dv[5];
        ext_en[50] = 1'b1; ext_val[50] = dv[4];
        ext_en[51] = 1'b1; ext_val[51] = dv[3];
        ext_en[54] = 1'b1; ext_val[54] = dv[2];
        ext_en[56] = 1'b1; ext_val[56] = dv[1];
        ext_en[58] = 1'b1; ext_val[58] = dv[0];
      end
    end
    repeat (20) @(posedge clk);
    // Release configuration data pins (they become user I/O).
    for (int p = 1; p <= 68; p++) if (p != 10 && p != 44 && p != 45 && p != 25 && p != 26) ext_en[p] = 1'b0;
  endtask
  task automatic power_up();
    ext_en = '0;
    ext_val = '1;
    ext_en[10] = 1'b1; ext_val[10] = 1'b1;     // PWRDWN inactive
    ext_en[44] = 1'b1; ext_val[44] = 1'b1;     // RESET inactive
    clb_a = '0; clb_b = '0; clb_c = '0; clb_d = '0; clb_k = '0;
    iob_o = '0; iob_ts = '0; io_clk = '0;
    por_n = 1'b0;
    repeat (3) @(posedge clk);
    por_n = 1'b1;
  endtask

  task automatic check_startup(input int lc, input string who);
    if (ev_gsr != lc + 1) fail($sformatf("%s: logic became active after %0d clocks, expected LC+1 = %0d", who, ev_gsr, lc + 1));
    if (ev_gts != lc + 2) fail($sformatf("%s: I/O became active after %0d clocks, expected LC+2 = %0d", who, ev_gts, lc + 2));
    if (ev_done != lc + 3) fail($sformatf("%s: DONE rose after %0d clocks, expected LC+3 = %0d", who, ev_done, lc + 3));
    if (!op0) fail($sformatf("%s: device not operating", who));
    if (len0 != 24'(lc)) fail($sformatf("%s: length count %0d != %0d", who, len0, lc));
    $display("INFO: %s start-up: logic %0d, I/O %0d, DONE %0d clocks (LC %0d)", who, ev_gsr, ev_gts, ev_done, lc);
  endtask

  // ---------------------------------------------------------------- dump
  task automatic dump(input string path, input int which);
    int fd = $fopen(path, "w");
    logic [CFG_BITS-1:0] c;
    clb_cfg_t cc [NUM_CLB];
    iob_cfg_t ic [NUM_IOB];
    glb_cfg_t g;
    string line;
    c = which == 0 ? cfg0 : cfg1;
    for (int n = 0; n < NUM_CLB; n++)
      cc[n] = which == 0 ? clbc0[n*CLB_CFG_W +: CLB_CFG_W] : clbc1[n*CLB_CFG_W +: CLB_CFG_W];
    for (int n = 0; n < NUM_IOB; n++)
      ic[n] = which == 0 ? iobc0[n*IOB_CFG_W +: IOB_CFG_W] : iobc1[n*IOB_CFG_W +: IOB_CFG_W];
    g = which == 0 ? glb0 : glb1;
    for (int f = 0; f < FRAMES; f++) begin
      line = "";
      for (int p = 0; p < FRAME_BITS; p++) line = {line, c[f * FRAME_BITS + p] ? "1" : "0"};
      $fdisplay(fd, "MEM %0d %s", f, line);
    end
    for (int n = 0; n < NUM_CLB; n++)
      $fdisplay(fd, "CLB %0d lut_f=%h lut_g=%h f_in1_a=%h f_in2_b=%h f_in3_c=%h f_in3_d=%h g_in1_a=%h g_in2_b=%h g_in3_c=%h g_in3_d=%h sep_fg=%h latch=%h clk_en=%h clk_sel_c=%h clk_inv=%h k_mux=%h set_en=%h set_sel_f=%h res_en=%h res_sel_g=%h x_sel_g=%h x_sel_f=%h y_sel_g=%h y_sel_f=%h",
        n, cc[n].lut_f, cc[n].lut_g, cc[n].f_in1_a, cc[n].f_in2_b, cc[n].f_in3_c, cc[n].f_in3_d,
        cc[n].g_in1_a, cc[n].g_in2_b, cc[n].g_in3_c, cc[n].g_in3_d, cc[n].sep_fg, cc[n].latch,
        cc[n].clk_en, cc[n].clk_sel_c, cc[n].clk_inv, cc[n].k_mux, cc[n].set_en, cc[n].set_sel_f,
        cc[n].res_en, cc[n].res_sel_g, cc[n].x_sel_g, cc[n].x_sel_f, cc[n].y_sel_g, cc[n].y_sel_f);
    for (int n = 0; n < NUM_IOB; n++)
      $fdisplay(fd, "IOB %0d in_reg=%h tri_ctl=%h buf_on=%h", n, ic[n].in_reg, ic[n].tri_ctl, ic[n].buf_on);
    $fdisplay(fd, "GLB done_pullup=%h ttl_inputs=%h readback_en=%h readback_once=%h",
              g.done_pullup, g.ttl_inputs, g.readback_en, g.readback_once);
    $fclose(fd);
  endtask

  // ---------------------------------------------------------------- scenarios
  string bits_path, bits2_path, dump_path, dump2_path, stim_path, out_path, route_path;
  int lc;

  initial begin
    if (!$value$plusargs("TEST=%s", test_name)) test_name = "load";
    void'($value$plusargs("MODE=%d", mode_sel));
    void'($value$plusargs("BITS=%s", bits_path));
    void'($value$plusargs("BITS2=%s", bits2_path));
    void'($value$plusargs("DUMP=%s", dump_path));
    void'($value$plusargs("DUMP2=%s", dump2_path));
    void'($value$plusargs("STIM=%s", stim_path));
    void'($value$plusargs("OUT=%s", out_path));
    if (!$value$plusargs("ROUTE=%s", route_path)) route_path = "";
    if ($bits(clb_cfg_t) != CLB_CFG_W || $bits(iob_cfg_t) != IOB_CFG_W)
      fail("package configuration widths do not match the struct definitions");
    $display("INFO: test %s mode %0d bits %s", test_name, mode_sel, bits_path);

    dut1_reset_n = (test_name == "daisy");
    power_up();
    set_mode(mode_sel);
    read_bits(bits_path);
    lc = stream_length();
    wait_config_state();
    clear_events();

    case (test_name)
      "load": begin
        load(mode_sel, 0);
        check_startup(lc, "load");
        if (!full0) fail("memory not full after DONE");
        dump(dump_path, 0);
`ifdef XC2064_FULL_CHIP
        if (!settled0) fail("interconnect not settled after DONE");
        if (route_path != "") begin
          int fd;
          fd = $fopen(route_path, "w");
          for (int n = 0; n < NUM_SINKS; n++)
            $fdisplay(fd, "SINK %0d %0d", n, dut0.u_route.sink_label[n*8 +: 8]);
          $fclose(fd);
        end
`endif
      end

      "startup_lc": begin
        // Directed check for start-up position: stop after exactly LC clocks (DONE must
        // remain Low), then supply the three additional clocks and check LC+1/LC+2/LC+3.
        for (int i = 0; i < lc; i++) slave_bit(i < nbits ? bits[i] : 1'b1);
        repeat (20) @(posedge clk);
        if (!full0) fail("startup_lc: memory not full after LC clocks");
        if (!gsr0) fail("startup_lc: internal logic active after LC clocks (expected LC+1)");
        if (!gts0) fail("startup_lc: I/O active after LC clocks (expected LC+2)");
        if (pad0[45] || op0) fail("startup_lc: DONE rose after LC clocks (expected LC+3)");
        slave_bit(lc < nbits ? bits[lc] : 1'b1);           // LC+1: internal logic active
        repeat (4) @(posedge clk);
        if (gsr0 || !gts0 || pad0[45] || op0)
          fail($sformatf("startup_lc: bad state at LC+1 (gsr=%0d gts=%0d done=%0d op=%0d)", gsr0, gts0, pad0[45], op0));
        slave_bit(lc + 1 < nbits ? bits[lc + 1] : 1'b1);   // LC+2: I/O active, HDC/LDC released
        repeat (4) @(posedge clk);
        if (gsr0 || gts0 || pad0[45] || op0)
          fail($sformatf("startup_lc: bad state at LC+2 (gsr=%0d gts=%0d done=%0d op=%0d)", gsr0, gts0, pad0[45], op0));
        slave_bit(lc + 2 < nbits ? bits[lc + 2] : 1'b1);   // LC+3: DONE released
        repeat (4) @(posedge clk);
        check_startup(lc, "startup_lc");
      end

      "daisy": begin
        if (dut1.u_config.state != 3'd3) fail("daisy: slave not ready when the lead started");
        load(mode_sel, 0);
        check_startup(lc, "daisy lead");
        if (!op1) fail("daisy: slave device not operating");
        if (len1 != 24'(lc)) fail($sformatf("daisy: slave length count %0d", len1));
        if (cnt1 != cnt0) fail($sformatf("daisy: slave counted %0d clocks, lead %0d", cnt1, cnt0));
        dump(dump_path, 0);
        dump(dump2_path, 1);
      end

      "abort": begin
        for (int i = 0; i < nbits / 2; i++) slave_bit(bits[i]);
        ext_val[44] = 1'b0;                     // RESET Low
        repeat (10) @(posedge clk);
        if (`CFG0.state == 3'd3) fail("abort: still configuring with RESET Low");
        ext_val[44] = 1'b1;
        wait_config_state();
        clear_events();
        load(0, 0);
        check_startup(lc, "abort reload");
        dump(dump_path, 0);
      end

      "reprog": begin
        load(0, 0);
        check_startup(lc, "first load");
        // Short glitches (1 and 2 reference clocks) on DONE/PROG must be ignored.
        ext_en[45] = 1'b1; ext_val[45] = 1'b0;
        @(posedge clk);
        ext_en[45] = 1'b0;
        repeat (8) @(posedge clk);
        if (!op0 || !pad0[45]) fail("reprog: 1-clock DONE/PROG glitch triggered reprogram");
        ext_en[45] = 1'b1; ext_val[45] = 1'b0;
        repeat (2) @(posedge clk);
        ext_en[45] = 1'b0;
        repeat (8) @(posedge clk);
        if (!op0 || !pad0[45]) fail("reprog: 2-clock DONE/PROG glitch triggered reprogram");
        // Confirmed Low pulse (4 reference clocks) triggers reprogram.
        ext_en[45] = 1'b1; ext_val[45] = 1'b0;
        repeat (4) @(posedge clk);
        ext_en[45] = 1'b0;
        repeat (4) @(posedge clk);
        if (op0) fail("reprog: device still operating after 4-clock PROG pulse");
        if (!gts0 || !gsr0) fail("reprog: outputs/storage not held during reconfiguration");
        read_bits(bits2_path);
        lc = stream_length();
        wait_config_state();
        clear_events();
        load(0, 0);
        check_startup(lc, "second load");
        dump(dump_path, 0);
      end

      "badstream": begin
        load(0, 200);
        if (op0 || ev_done >= 0) fail("badstream: DONE rose although a frame is missing");
        if (full0) fail("badstream: memory reported full");
        $display("INFO: badstream: %0d clocks applied, DONE Low, memory full=%0d", edges, full0);
      end

      "pwrdwn": begin
        load(0, 0);
        check_startup(lc, "pwrdwn load");
        // Drive every CLB input High for a while so that storage can be set.
        clb_a = '1; clb_b = '1; clb_c = '1; clb_d = '1; clb_k = '1;
        repeat (4) @(posedge clk);
        ext_val[10] = 1'b0;                     // PWRDWN Low
        repeat (6) @(posedge clk);
        if (pad0[45]) fail("pwrdwn: DONE not Low during power-down");
        for (int n = 0; n < NUM_IOB; n++) begin
          if (oe0[IOB_PIN[7*n +: 7]]) fail($sformatf("pwrdwn: IOB %0d still driving", n));
          if (iob_i0[n] != !iobc0[n*IOB_CFG_W + 2])
            fail($sformatf("pwrdwn: IOB %0d input %0d (in_reg %0d)", n, iob_i0[n], iobc0[n*IOB_CFG_W + 2]));
        end
        if (!gsr0) fail("pwrdwn: storage reset not asserted");
        ext_val[10] = 1'b1;
        repeat (3) @(posedge clk);
        if (pad0[45]) fail("pwrdwn: DONE not held Low after PWRDWN returned High");
        repeat (6) @(posedge clk);
        if (!pad0[45] || !op0) fail("pwrdwn: device did not resume");
        ext_val[44] = 1'b0;                     // RESET after configuration
        #1;
        if (!gsr0 || q0 != '0) fail("pwrdwn: RESET did not reset all CLB storage");
        repeat (4) @(posedge clk);
        if (!op0) fail("pwrdwn: RESET after configuration must not reconfigure");
        ext_val[44] = 1'b1;
        $display("INFO: pwrdwn/RESET checks done");
      end

      "vectors": begin
        int fi, fo, step, r;
        logic [63:0] va, vb, vc, vd, vk;
        logic [57:0] vext, vo, vts;
        logic [3:0] vclk;
        load(0, 0);
        check_startup(lc, "vectors load");
        fi = $fopen(stim_path, "r");
        fo = $fopen(out_path, "w");
        step = 0;
        while (!$feof(fi)) begin
          r = $fscanf(fi, "%h %h %h %h %h %h %h %h %h\n", va, vb, vc, vd, vk, vext, vo, vts, vclk);
          if (r != 9) break;
          clb_a = va; clb_b = vb; clb_c = vc; clb_d = vd; clb_k = vk;
          iob_o = vo; iob_ts = vts; io_clk = vclk;
          for (int n = 0; n < NUM_IOB; n++) begin
            ext_en[IOB_PIN[7*n +: 7]] = 1'b1;
            ext_val[IOB_PIN[7*n +: 7]] = vext[n];
          end
          #20;
          begin
            logic [57:0] oe_v, out_v;
            for (int n = 0; n < NUM_IOB; n++) begin
              oe_v[n] = oe0[IOB_PIN[7*n +: 7]];
              out_v[n] = out0[IOB_PIN[7*n +: 7]] & oe0[IOB_PIN[7*n +: 7]];
            end
            $fdisplay(fo, "%h %h %h %h %h %h", x0, y0, q0, iob_i0, oe_v, out_v & oe_v);
          end
          step++;
        end
        $fclose(fi);
        $fclose(fo);
        $display("INFO: vectors: %0d steps applied", step);
      end

      "readback": begin
        // Configure, then trigger readback on M0/RTRIG and clock CCLK; record M1/RDATA after
        // every rising CCLK edge (one line per readback request, +RBCOUNT requests).
        int fo, nreq, nclk;
        string line;
        load(0, 0);
        check_startup(lc, "readback load");
        if (!$value$plusargs("RBCOUNT=%d", nreq)) nreq = 1;
        if (!$value$plusargs("RBCLKS=%d", nclk)) nclk = 11700;
        fo = $fopen(out_path, "w");
        ext_en[25] = 1'b0;                      // M1 becomes RDATA (board resistor reads High)
        for (int r = 0; r < nreq; r++) begin
          ext_en[26] = 1'b1;
          ext_val[26] = 1'b0;                   // M0/RTRIG Low ...
          repeat (6) @(posedge clk);
          ext_val[26] = 1'b1;                   // ... then High: read trigger
          repeat (6) @(posedge clk);
          line = "";
          for (int k = 0; k < nclk; k++) begin
            ext_en[60] = 1'b1;
            ext_val[60] = 1'b0;
            repeat (4) @(posedge clk);
            ext_val[60] = 1'b1;
            repeat (4) @(posedge clk);
            line = {line, (oe0[25] ? (out0[25] ? "1" : "0") : "z")};
          end
          $fdisplay(fo, "%s", line);
          if (`CFG0.rb_active) fail("readback still active after the CCLK sequence");
        end
        $fclose(fo);
        if (!op0) fail("readback disturbed operation");
        $display("INFO: readback: %0d requests x %0d CCLK", nreq, nclk);
      end

      "osc": begin
        // Crystal model: XTL2 (P43) follows XTL1 (P46) after +XTALNS; with the inverting
        // amplifier this oscillates at 1 / (2 * XTALNS). Reports the XTL1 rising edges seen
        // after start-up and the pad levels at the end (+OUT).
        int fo, half, edges, run;
        logic prev46;
        if (!$value$plusargs("XTALNS=%d", half)) half = 200;
        if (!$value$plusargs("RUNNS=%d", run)) run = 20000;
        fork
          forever begin                         // delay line sampled every half period
            #(half);
            ext_val[43] = pad0[46];
          end
        join_none
        ext_en[43] = 1'b1;
        ext_val[43] = 1'b0;
        edges = 0;
        fork                                    // XTL1 rising edges seen by ACLK while operating
          begin
            prev46 = 1'b1;
            forever begin
              #1;
              if (op0 && pad0[46] && !prev46) edges++;
              prev46 = op0 ? pad0[46] : 1'b1;
            end
          end
        join_none
        load(0, 0);
        ext_en[43] = 1'b1;                      // the loader releases user pins: reattach
        check_startup(lc, "osc load");
        #(run);
        #(half / 2);
        fo = $fopen(out_path, "w");
        $fdisplay(fo, "EDGES %0d", edges);
        $fdisplay(fo, "%h", {pad0, 1'b0});
        $fclose(fo);
        if (edges == 0) fail("oscillator did not run");
        $display("INFO: osc: %0d XTL1 rising edges after start-up", edges);
        // Verify PWRDWN places XTL1 in high impedance and resumes after release.
        ext_val[10] = 1'b0;
        repeat (6) @(posedge clk);
        if (oe0[46]) fail("osc: XTL1 still driven during PWRDWN");
        ext_val[10] = 1'b1;
        repeat (8) @(posedge clk);
        if (!oe0[46]) fail("osc: XTL1 did not resume after PWRDWN");
      end

      "pintime": begin
        // Timing simulation (XC2064_TIMING): like pinvec, with the interconnect delays of
        // +DLY loaded after configuration; per step also the time (ps) from applying the
        // vector to the last change of any pad within 300 ns.
        int fi, fo, r;
        logic [68:0] vval, ven;
        logic [68:1] pads_prev;
        longint t0, tl;
        real now_ns;
        string dly_path;
        load(0, 0);
        check_startup(lc, "pintime load");
`ifdef XC2064_TIMING
        if ($value$plusargs("DLY=%s", dly_path)) begin
          int unsigned tmp [NUM_SINKS];
          $readmemh(dly_path, tmp);
          for (int k = 0; k < NUM_SINKS; k++) dut0.u_route.sink_dly_ps[k] = tmp[k];
        end
`endif
        fi = $fopen(stim_path, "r");
        fo = $fopen(out_path, "w");
        while (!$feof(fi)) begin
          r = $fscanf(fi, "%h %h\n", vval, ven);
          if (r != 2) break;
          for (int p = 1; p <= 68; p++) begin
            if (ven[p]) begin
              ext_en[p] = 1'b1;
              ext_val[p] = vval[p];
            end else if (p == 44 || p == 10) begin
              ext_en[p] = 1'b1;
              ext_val[p] = 1'b1;
            end else if (p != 25 && p != 26) begin
              ext_en[p] = 1'b0;
            end
          end
          now_ns = $realtime;                   // via a real: casting $realtime * 1000.0
          t0 = longint'(now_ns * 1000.0);       // directly drops the fraction in Verilator 5.020
          tl = t0;
          pads_prev = pad0;
          for (int k = 0; k < 30000; k++) begin    // 300 ns in 10 ps steps
            #0.01;
            if (pad0 != pads_prev) begin
              now_ns = $realtime;
              tl = longint'(now_ns * 1000.0);
              pads_prev = pad0;
            end
          end
          $fdisplay(fo, "%h %0d", {pad0, 1'b0}, tl - t0);
        end
        $fclose(fi);
        $fclose(fo);
      end

      "pinvec": begin
        // Pin-level vectors on the configured chip: per line the levels of the driven pads
        // and their mask; every other user pad is released. Writes the resolved pad levels.
        int fi, fo, r, step;
        logic [68:0] vval, ven;
        load(0, 0);
        check_startup(lc, "pinvec load");
        fi = $fopen(stim_path, "r");
        fo = $fopen(out_path, "w");
        step = 0;
        while (!$feof(fi)) begin
          r = $fscanf(fi, "%h %h\n", vval, ven);
          if (r != 2) break;
          for (int p = 1; p <= 68; p++) begin
            if (ven[p]) begin
              ext_en[p] = 1'b1;
              ext_val[p] = vval[p];
            end else if (p == 44 || p == 10) begin
              ext_en[p] = 1'b1;
              ext_val[p] = 1'b1;
            end else if (p != 25 && p != 26) begin
              ext_en[p] = 1'b0;
            end
          end
          #40;
          $fdisplay(fo, "%h", {pad0, 1'b0});
          step++;
        end
        $fclose(fi);
        $fclose(fo);
        $display("INFO: pinvec: %0d steps applied", step);
      end

      default: fail({"unknown test ", test_name});
    endcase

    if (errors == 0) $display("TEST PASSED: %s (mode %0d)", test_name, mode_sel);
    else $display("TEST FAILED: %s with %0d errors", test_name, errors);
    $finish;
  end

endmodule
