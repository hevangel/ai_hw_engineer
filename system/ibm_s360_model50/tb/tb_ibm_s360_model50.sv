// Self-checking system testbench for IBM System/360 Model 50 (2050G, #396).
//
// Exercises:
//   Test 1: 128 KiB upper-core execution (0x018000), bounds check (0x020000),
//           STOP/START resume preserving GPRs, and INTERRUPT key (0x0040).
//   Test 2: Selector Channel 1 Dual-Disk IPL (0x190 SYSRES -> copy to 0x191
//           WORK01 -> read back from 0x191 -> print "M50DISK!" on 1403 0x00E).
//   Test 3: Selector Channel 2 Dual-Tape IPL (0x280 -> write "S360/50!" to
//           0x281 -> Rewind 0x281 -> Read back -> echo on 1052 Console 0x01F).
//   Test 4: Card IPL (0x00C) -> 2540 Punch (0x00D) & failed IPL (0x299).

`timescale 1ns/1ps

module tb_ibm_s360_model50;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst_n = 1'b0;
  logic        panel_sys_reset = 1'b0;
  logic        panel_load      = 1'b0;
  logic [10:0] panel_load_unit = 11'h190;
  logic        panel_start     = 1'b0;
  logic        panel_stop      = 1'b0;
  logic        panel_ext_int   = 1'b0;
  logic [23:0] panel_addr      = 24'd0;
  logic [31:0] panel_data_in   = 32'd0;
  logic        panel_store_btn = 1'b0;
  logic [31:0] panel_data_out;

  logic        lamp_system, lamp_manual, lamp_wait, lamp_load;
  logic [63:0] psw;
  logic [511:0] gpr_dbg;
  logic [255:0] fpr_dbg;
  logic        retire;
  logic [23:0] retire_ia;

  // Channel 0 peripherals
  logic       cr_eof_key = 1'b0;
  logic       cr_wr_en   = 1'b0;
  logic [7:0] cr_wr_data = 8'd0;
  logic       cr_commit  = 1'b0;
  logic [2:0] cr_cards_queued;

  logic       cp_punch_valid, cp_punch_done;
  logic [7:0] cp_punch_data;

  logic       prt_valid, prt_eol, prt_form_feed;
  logic [7:0] prt_data;
  logic [1:0] prt_space_lines;
  logic [3:0] prt_skip_ch;

  logic       con_tx_valid, con_tx_cr, con_alarm, con_proceed_lamp;
  logic [7:0] con_tx_data;
  logic       con_rx_push   = 1'b0;
  logic [7:0] con_rx_data   = 8'd0;
  logic       con_rx_commit = 1'b0;

  // Selector Channel 1: dual 2311 backing stores (8 KiB each)
  logic [19:0] disk0_addr, disk1_addr;
  logic        disk0_we, disk1_we;
  logic [7:0]  disk0_wdata, disk1_wdata;
  logic [7:0]  disk0_rdata, disk1_rdata;
  logic [7:0]  disk0_img [0:8191];
  logic [7:0]  disk1_img [0:8191];

  assign disk0_rdata = disk0_img[disk0_addr[12:0]];
  assign disk1_rdata = disk1_img[disk1_addr[12:0]];
  always @(posedge clk) begin
    if (disk0_we) disk0_img[disk0_addr[12:0]] <= disk0_wdata;
    if (disk1_we) disk1_img[disk1_addr[12:0]] <= disk1_wdata;
  end

  // Selector Channel 2: dual 2400 backing stores (4 KiB each)
  logic        tape0_at_load_pt, tape0_unload_pulse;
  logic [19:0] tape0_cur_pos, tape0_addr;
  logic        tape0_we;
  logic [7:0]  tape0_wdata, tape0_rdata;
  logic [7:0]  tape0_img [0:4095];

  logic        tape1_at_load_pt, tape1_unload_pulse;
  logic [19:0] tape1_cur_pos, tape1_addr;
  logic        tape1_we;
  logic [7:0]  tape1_wdata, tape1_rdata;
  logic [7:0]  tape1_img [0:4095];

  assign tape0_rdata = tape0_img[tape0_addr[11:0]];
  assign tape1_rdata = tape1_img[tape1_addr[11:0]];
  always @(posedge clk) begin
    if (tape0_we) tape0_img[tape0_addr[11:0]] <= tape0_wdata;
    if (tape1_we) tape1_img[tape1_addr[11:0]] <= tape1_wdata;
  end

  ibm_s360_model50 #(
      .MEM_WORDS    (32768), // 128 KiB (2050G)
      .TAPE_BYTES   (4096),
      .TIMER_PERIOD (50000)
  ) dut (
      .clk                   (clk),
      .rst_n                 (rst_n),
      .panel_sys_reset_pulse (panel_sys_reset),
      .panel_load_pulse      (panel_load),
      .panel_load_unit       (panel_load_unit),
      .panel_start_pulse     (panel_start),
      .panel_stop_pulse      (panel_stop),
      .panel_ext_int_pulse   (panel_ext_int),
      .panel_addr            (panel_addr),
      .panel_data_in         (panel_data_in),
      .panel_store_btn       (panel_store_btn),
      .panel_data_out        (panel_data_out),
      .lamp_system           (lamp_system),
      .lamp_manual           (lamp_manual),
      .lamp_wait             (lamp_wait),
      .lamp_load             (lamp_load),
      .psw                   (psw),
      .gpr_dbg               (gpr_dbg),
      .fpr_dbg               (fpr_dbg),
      .retire                (retire),
      .retire_ia             (retire_ia),
      .cr_online             (1'b1),
      .cr_eof_key            (cr_eof_key),
      .cr_wr_en              (cr_wr_en),
      .cr_wr_data            (cr_wr_data),
      .cr_commit             (cr_commit),
      .cr_cards_queued       (cr_cards_queued),
      .cp_online             (1'b1),
      .cp_punch_valid        (cp_punch_valid),
      .cp_punch_data         (cp_punch_data),
      .cp_punch_done         (cp_punch_done),
      .prt_online            (1'b1),
      .prt_valid             (prt_valid),
      .prt_data              (prt_data),
      .prt_eol               (prt_eol),
      .prt_space_lines       (prt_space_lines),
      .prt_form_feed         (prt_form_feed),
      .con_online            (1'b1),
      .con_tx_valid          (con_tx_valid),
      .con_tx_data           (con_tx_data),
      .con_tx_cr             (con_tx_cr),
      .con_alarm             (con_alarm),
      .con_proceed_lamp      (con_proceed_lamp),
      .con_rx_push           (con_rx_push),
      .con_rx_data           (con_rx_data),
      .con_rx_commit         (con_rx_commit),
      .disk0_online          (1'b1),
      .disk0_addr            (disk0_addr),
      .disk0_we              (disk0_we),
      .disk0_wdata           (disk0_wdata),
      .disk0_rdata           (disk0_rdata),
      .disk1_online          (1'b1),
      .disk1_addr            (disk1_addr),
      .disk1_we              (disk1_we),
      .disk1_wdata           (disk1_wdata),
      .disk1_rdata           (disk1_rdata),
      .tape0_online          (1'b1),
      .tape0_write_ring      (1'b1),
      .tape0_at_load_pt      (tape0_at_load_pt),
      .tape0_unload_pulse    (tape0_unload_pulse),
      .tape0_cur_pos         (tape0_cur_pos),
      .tape0_addr            (tape0_addr),
      .tape0_we              (tape0_we),
      .tape0_wdata           (tape0_wdata),
      .tape0_rdata           (tape0_rdata),
      .tape1_online          (1'b1),
      .tape1_write_ring      (1'b1),
      .tape1_at_load_pt      (tape1_at_load_pt),
      .tape1_unload_pulse    (tape1_unload_pulse),
      .tape1_cur_pos         (tape1_cur_pos),
      .tape1_addr            (tape1_addr),
      .tape1_we              (tape1_we),
      .tape1_wdata           (tape1_wdata),
      .tape1_rdata           (tape1_rdata)
  );

  // Output capture monitors
  logic [7:0] con_cap [0:31];
  int         con_cap_len = 0;
  bit         con_cr_seen = 1'b0;

  logic [7:0] prt_cap [0:31];
  int         prt_cap_len = 0;

  logic [7:0] pch_cap [0:79];
  int         pch_cap_len = 0;
  bit         pch_done_seen = 1'b0;

  always @(posedge clk) begin
    if (rst_n) begin
      if (con_tx_valid && con_cap_len < 32) begin
        con_cap[con_cap_len] <= con_tx_data;
        con_cap_len <= con_cap_len + 1;
      end
      if (con_tx_cr) con_cr_seen <= 1'b1;
      if (prt_valid && prt_cap_len < 32) begin
        prt_cap[prt_cap_len] <= prt_data;
        prt_cap_len <= prt_cap_len + 1;
      end
      if (cp_punch_valid && pch_cap_len < 80) begin
        pch_cap[pch_cap_len] <= cp_punch_data;
        pch_cap_len <= pch_cap_len + 1;
      end
      if (cp_punch_done) pch_done_seen <= 1'b1;
    end
  end

  int checks = 0;
  int errors = 0;

  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic panel_alter(input logic [23:0] a, input logic [31:0] d);
    panel_addr = a;
    panel_data_in = d;
    panel_store_btn = 1'b1;
    @(posedge clk);
    #1;
    panel_store_btn = 1'b0;
  endtask

  task automatic panel_display_check(input logic [23:0] a, input logic [31:0] exp, input string msg);
    panel_addr = a;
    #1;
    checks++;
    if (panel_data_out !== exp) begin
      $display("FAIL: core[%06h] = %08h, expected %08h (%0s)", a, panel_data_out, exp, msg);
      errors++;
    end
  endtask

  task automatic reset_system();
    for (int i = 0; i < 8192; i++) begin
      disk0_img[i] = 8'hFF;
      disk1_img[i] = 8'hFF;
    end
    for (int i = 0; i < 4096; i++) begin
      tape0_img[i] = 8'h00;
      tape1_img[i] = 8'h00;
    end
    con_cap_len = 0; con_cr_seen = 1'b0;
    prt_cap_len = 0;
    pch_cap_len = 0; pch_done_seen = 1'b0;
    panel_sys_reset = 1'b0; panel_load = 1'b0;
    panel_start = 1'b0; panel_stop = 1'b0; panel_ext_int = 1'b0;
    panel_store_btn = 1'b0;
    cr_eof_key = 1'b0; cr_wr_en = 1'b0; cr_commit = 1'b0;
    con_rx_push = 1'b0; con_rx_commit = 1'b0;
    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
  endtask

  task automatic press_load(input logic [10:0] unit);
    panel_load_unit = unit;
    panel_load = 1'b1;
    @(posedge clk);
    #1;
    panel_load = 1'b0;
  endtask

  task automatic write_ckd_rec0(input int trk_off, input int r, input int dlen,
                                input logic [31:0] w0, input logic [31:0] w1,
                                input logic [31:0] w2, input logic [31:0] w3,
                                input logic [31:0] w4, input logic [31:0] w5,
                                input logic [31:0] w6, input logic [31:0] w7,
                                input logic [31:0] w8, input logic [31:0] w9,
                                input logic [31:0] w10, input logic [31:0] w11);
    disk0_img[trk_off + 0] = 8'd0;
    disk0_img[trk_off + 1] = 8'd0;
    disk0_img[trk_off + 2] = 8'd0;
    disk0_img[trk_off + 3] = 8'd0;
    disk0_img[trk_off + 4] = r[7:0];
    disk0_img[trk_off + 5] = 8'd0;
    disk0_img[trk_off + 6] = dlen[15:8];
    disk0_img[trk_off + 7] = dlen[7:0];
    {disk0_img[trk_off +  8], disk0_img[trk_off +  9], disk0_img[trk_off + 10], disk0_img[trk_off + 11]} = w0;
    {disk0_img[trk_off + 12], disk0_img[trk_off + 13], disk0_img[trk_off + 14], disk0_img[trk_off + 15]} = w1;
    {disk0_img[trk_off + 16], disk0_img[trk_off + 17], disk0_img[trk_off + 18], disk0_img[trk_off + 19]} = w2;
    {disk0_img[trk_off + 20], disk0_img[trk_off + 21], disk0_img[trk_off + 22], disk0_img[trk_off + 23]} = w3;
    {disk0_img[trk_off + 24], disk0_img[trk_off + 25], disk0_img[trk_off + 26], disk0_img[trk_off + 27]} = w4;
    {disk0_img[trk_off + 28], disk0_img[trk_off + 29], disk0_img[trk_off + 30], disk0_img[trk_off + 31]} = w5;
    {disk0_img[trk_off + 32], disk0_img[trk_off + 33], disk0_img[trk_off + 34], disk0_img[trk_off + 35]} = w6;
    {disk0_img[trk_off + 36], disk0_img[trk_off + 37], disk0_img[trk_off + 38], disk0_img[trk_off + 39]} = w7;
    {disk0_img[trk_off + 40], disk0_img[trk_off + 41], disk0_img[trk_off + 42], disk0_img[trk_off + 43]} = w8;
    {disk0_img[trk_off + 44], disk0_img[trk_off + 45], disk0_img[trk_off + 46], disk0_img[trk_off + 47]} = w9;
    {disk0_img[trk_off + 48], disk0_img[trk_off + 49], disk0_img[trk_off + 50], disk0_img[trk_off + 51]} = w10;
    {disk0_img[trk_off + 52], disk0_img[trk_off + 53], disk0_img[trk_off + 54], disk0_img[trk_off + 55]} = w11;
  endtask

  task automatic push_card(input logic [31:0] w0, input logic [31:0] w1,
                           input logic [31:0] w2, input logic [31:0] w3,
                           input logic [31:0] w4, input logic [31:0] w5,
                           input logic [31:0] w6, input logic [31:0] w7);
    logic [7:0] c [0:79];
    for (int i = 0; i < 80; i++) c[i] = 8'h40;
    {c[0],  c[1],  c[2],  c[3]}  = w0;
    {c[4],  c[5],  c[6],  c[7]}  = w1;
    {c[8],  c[9],  c[10], c[11]} = w2;
    {c[12], c[13], c[14], c[15]} = w3;
    {c[16], c[17], c[18], c[19]} = w4;
    {c[20], c[21], c[22], c[23]} = w5;
    {c[24], c[25], c[26], c[27]} = w6;
    {c[28], c[29], c[30], c[31]} = w7;
    for (int i = 0; i < 80; i++) begin
      cr_wr_en = 1'b1; cr_wr_data = c[i]; @(posedge clk);
    end
    cr_wr_en = 1'b0; cr_commit = 1'b1; @(posedge clk); cr_commit = 1'b0; @(posedge clk);
  endtask

  initial begin
    // =========================================================================
    // Test 1: 128 KiB upper-core execution (0x018000), bounds check (0x020000),
    //         STOP/START resume preserving GPRs, and INTERRUPT key (0x0040).
    // =========================================================================
    reset_system();
    check(lamp_manual && !lamp_system, "2050 resets into MANUAL state");

    // Verify 128 KiB upper-core ALTER/DISPLAY and 0x020000 out-of-range non-aliasing
    panel_alter(24'h01_8000, 32'h4120_0050); // LA 2,0x50 at 0x018000
    panel_alter(24'h01_8004, 32'h5020_0200); // ST 2,0x200
    panel_alter(24'h01_8008, 32'h8200_0210); // LPSW 0x210 (Wait + Ext mask ON)
    panel_alter(24'h02_0000, 32'hDEAD_BEEF); // out-of-range (>128 KiB) -> must NOT alias 0x000000
    panel_display_check(24'h01_8000, 32'h4120_0050, "128 KiB upper core ALTER/DISPLAY at 0x018000");
    panel_display_check(24'h02_0000, 32'h0000_0000, "Out-of-range DISPLAY at 0x020000 returns 0");

    // External New PSW at 0x58 -> 0x018100 (upper core handler!)
    panel_alter(24'h00_0058, 32'h0000_0000);
    panel_alter(24'h00_005C, 32'h0001_8100);
    panel_alter(24'h01_8100, 32'h5020_0204); // ST 2,0x204 (proves GPR2 survived STOP/START + WAIT)
    panel_alter(24'h01_8104, 32'h4130_0050); // LA 3,0x50
    panel_alter(24'h01_8108, 32'h07F3_0000); // wait no, self-loop: use LA 15,0x10C(14) or BC via base
    // Simpler: branch to 0x000300 self-loop
    panel_alter(24'h01_8104, 32'h47F0_0300);
    panel_alter(24'h00_0300, 32'h47F0_0300);

    // Bootstrap at 0x100: LPSW 0x220 -> jumps into upper core 0x018000!
    panel_alter(24'h00_0220, 32'h0000_0000);
    panel_alter(24'h00_0224, 32'h0001_8000);
    panel_alter(24'h00_0210, 32'h0102_0000); // Ext mask ON, Wait ON
    panel_alter(24'h00_0214, 32'h0001_800C);
    panel_alter(24'h00_0100, 32'h8200_0220);
    panel_alter(24'h00_0200, 32'h0000_0000);
    panel_alter(24'h00_0204, 32'h0000_0000);

    panel_start = 1'b1; @(posedge clk); #1; panel_start = 1'b0;
    repeat (120) @(posedge clk);
    check(lamp_wait, "2050 entered WAIT state from upper core (0x018000)");
    // STOP then INTERRUPT while stopped then START
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    repeat (10) @(posedge clk);
    panel_display_check(24'h00_0200, 32'h0000_0050, "Upper-core code at 0x018000 stored 0x50");
    panel_ext_int = 1'b1; @(posedge clk); #1; panel_ext_int = 1'b0;
    repeat (10) @(posedge clk);
    panel_start = 1'b1; @(posedge clk); #1; panel_start = 1'b0;
    repeat (120) @(posedge clk);
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    repeat (10) @(posedge clk);
    panel_display_check(24'h00_0018, 32'h0102_0040, "2050 INTERRUPT key recorded code 0x0040");
    panel_display_check(24'h00_0204, 32'h0000_0050, "Upper-core handler at 0x018100 preserved GPR2=0x50");

    // =========================================================================
    // Test 2: Selector Channel 1 Dual-Disk IPL (0x190 SYSRES -> copy R3 to
    //         0x191 WORK01 -> read back from 0x191 -> print "M50DISK!" on 1403).
    // =========================================================================
    reset_system();
    // Pre-format 0x191 (WORK01) Cyl 0 Head 0 R1 with 8-byte placeholder so Write Data (0x05) updates it
    disk1_img[0] = 8'd0; disk1_img[1] = 8'd0; disk1_img[2] = 8'd0; disk1_img[3] = 8'd0;
    disk1_img[4] = 8'd1; disk1_img[5] = 8'd0; disk1_img[6] = 8'd0; disk1_img[7] = 8'd8;
    for (int i = 0; i < 8; i++) disk1_img[8 + i] = 8'h40;

    // 0x190 (SYSRES) Cyl 0 Head 0 R1 (24B): IPL PSW IA=0x0400 + IPL CCW1 Read 96B -> 0x400
    write_ckd_rec0(0, 1, 24,
        32'h0000_0000, 32'h0000_0400,
        32'h0600_0400, 32'h2000_0060,
        32'h0000_0000, 32'h0000_0000,
        0, 0, 0, 0, 0, 0);

    // 0x190 R2 (96B) loaded at 0x0400..0x045F:
    //   0x400: LA 1,0x438; ST 1,0x48; SIO 0x190 (Read R3 8B -> 0x500); TIO loop (0x40C)
    //   0x414: LA 1,0x440; ST 1,0x48; SIO 0x191 (Write Data 8B from 0x500); TIO loop (0x420)
    //   0x428: LA 1,0x448; ST 1,0x48; SIO 0x191 (Seek 0 + Read Data 8B -> 0x510); TIO loop (0x434)?
    //   Keep it compact:
    //   0x400: 4110 0440 (LA 1,0x440)  0x404: 5010 0048 (ST 1,0x48)
    //   0x408: 9C00 0190 (SIO 190)     0x40C: 9D00 0190 (TIO 190)  0x410: 4720 040C
    //   0x414: 4110 0448 (LA 1,0x448)  0x418: 5010 0048 (ST 1,0x48)
    //   0x41C: 9C00 0191 (SIO 191)     0x420: 9D00 0191 (TIO 191)  0x424: 4720 0420
    //   0x428: 4110 0458 (LA 1,0x458)  0x42C: 5010 0048 (ST 1,0x48)
    //   0x430: 9C00 000E (SIO 00E)     0x434: 47F0 0434 (self-loop)
    //   0x440: 0600 0500 2000 0008 (2311 #0 Read Data 8B -> 0x500)
    //   0x448: 0500 0500 6000 0008 (2311 #1 Write Data 8B from 0x500, CC|SLI)
    //   0x450: 0600 0510 2000 0008 (2311 #1 Read Data 8B -> 0x510, SLI) -- wait after Write, seek 0 first!
    //   Let's chain: 0x448 = Write 0x500 -> 0x191 R1 (CC), 0x450 = Seek(0x438=000000000000) CC, 0x458 = Read 0x191 -> 0x510!
    //   Even cleaner: put CCWs at 0x440..0x467 (104 bytes = 0x68).
    disk0_img[0 + 8 + 15] = 8'h68; // update R1 CCW1 count = 104 bytes
    disk0_img[32 + 0] = 8'd0; disk0_img[32 + 1] = 8'd0; disk0_img[32 + 2] = 8'd0; disk0_img[32 + 3] = 8'd0;
    disk0_img[32 + 4] = 8'd2; disk0_img[32 + 5] = 8'd0; disk0_img[32 + 6] = 8'd0; disk0_img[32 + 7] = 8'd104;
    // Code at 0x400..0x437 (56B) + zero seek arg at 0x438..0x43F (8B) + CCWs at 0x440..0x467 (40B)
    {disk0_img[40+ 0], disk0_img[40+ 1], disk0_img[40+ 2], disk0_img[40+ 3]} = 32'h4110_0440;
    {disk0_img[40+ 4], disk0_img[40+ 5], disk0_img[40+ 6], disk0_img[40+ 7]} = 32'h5010_0048;
    {disk0_img[40+ 8], disk0_img[40+ 9], disk0_img[40+10], disk0_img[40+11]} = 32'h9C00_0190;
    {disk0_img[40+12], disk0_img[40+13], disk0_img[40+14], disk0_img[40+15]} = 32'h9D00_0190;
    {disk0_img[40+16], disk0_img[40+17], disk0_img[40+18], disk0_img[40+19]} = 32'h4720_040C;
    {disk0_img[40+20], disk0_img[40+21], disk0_img[40+22], disk0_img[40+23]} = 32'h4110_0448;
    {disk0_img[40+24], disk0_img[40+25], disk0_img[40+26], disk0_img[40+27]} = 32'h5010_0048;
    {disk0_img[40+28], disk0_img[40+29], disk0_img[40+30], disk0_img[40+31]} = 32'h9C00_0191;
    {disk0_img[40+32], disk0_img[40+33], disk0_img[40+34], disk0_img[40+35]} = 32'h9D00_0191;
    {disk0_img[40+36], disk0_img[40+37], disk0_img[40+38], disk0_img[40+39]} = 32'h4720_0420;
    {disk0_img[40+40], disk0_img[40+41], disk0_img[40+42], disk0_img[40+43]} = 32'h4110_0460;
    {disk0_img[40+44], disk0_img[40+45], disk0_img[40+46], disk0_img[40+47]} = 32'h5010_0048;
    {disk0_img[40+48], disk0_img[40+49], disk0_img[40+50], disk0_img[40+51]} = 32'h9C00_000E;
    {disk0_img[40+52], disk0_img[40+53], disk0_img[40+54], disk0_img[40+55]} = 32'h47F0_0434;
    // 0x438..0x43F: 6-byte Seek arg (0000 0000 0000)
    {disk0_img[40+56], disk0_img[40+57], disk0_img[40+58], disk0_img[40+59]} = 32'h0000_0000;
    {disk0_img[40+60], disk0_img[40+61], disk0_img[40+62], disk0_img[40+63]} = 32'h0000_0000;
    // 0x440: 0x190 Read Data 8B -> 0x012000 (upper core!)
    {disk0_img[40+64], disk0_img[40+65], disk0_img[40+66], disk0_img[40+67]} = 32'h0601_2000;
    {disk0_img[40+68], disk0_img[40+69], disk0_img[40+70], disk0_img[40+71]} = 32'h2000_0008;
    // 0x448: 0x191 Write Data 8B from 0x012000 (CC|SLI)
    {disk0_img[40+72], disk0_img[40+73], disk0_img[40+74], disk0_img[40+75]} = 32'h0501_2000;
    {disk0_img[40+76], disk0_img[40+77], disk0_img[40+78], disk0_img[40+79]} = 32'h6000_0008;
    // 0x450: 0x191 Seek 0 (6B from 0x438, CC|SLI)
    {disk0_img[40+80], disk0_img[40+81], disk0_img[40+82], disk0_img[40+83]} = 32'h0700_0438;
    {disk0_img[40+84], disk0_img[40+85], disk0_img[40+86], disk0_img[40+87]} = 32'h6000_0006;
    // 0x458: 0x191 Read Data 8B -> 0x012100 (SLI)
    {disk0_img[40+88], disk0_img[40+89], disk0_img[40+90], disk0_img[40+91]} = 32'h0601_2100;
    {disk0_img[40+92], disk0_img[40+93], disk0_img[40+94], disk0_img[40+95]} = 32'h2000_0008;
    // 0x460: 0x00E 1403 Write+Space1 8B from 0x012100 (SLI)
    {disk0_img[40+96], disk0_img[40+97], disk0_img[40+98], disk0_img[40+99]} = 32'h0901_2100;
    {disk0_img[40+100], disk0_img[40+101], disk0_img[40+102], disk0_img[40+103]} = 32'h2000_0008;

    // 0x190 R3 at offset 32 + 8 + 104 = 144: "M50DISK!" (D4 F5 F0 C4 C9 E2 D2 5A)
    write_ckd_rec0(144, 3, 8,
        32'hD4F5_F0C4, 32'hC9E2_D25A,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0);

    press_load(11'h190);
    repeat (2500) @(posedge clk);

    check(!lamp_load, "Model 50 Disk IPL from 0x190 completed");
    check({disk1_img[8], disk1_img[9], disk1_img[10], disk1_img[11]} === 32'hD4F5_F0C4 &&
          {disk1_img[12], disk1_img[13], disk1_img[14], disk1_img[15]} === 32'hC9E2_D25A,
          "Disk-to-disk copy wrote 'M50DISK!' onto 0x191 (WORK01)");
    check(prt_cap_len == 8, "Dual-disk monitor printed 8 bytes on 1403");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hD4F5_F0C4 &&
          {prt_cap[4], prt_cap[5], prt_cap[6], prt_cap[7]} === 32'hC9E2_D25A,
          "Dual-disk monitor read back from 0x191 and printed 'M50DISK!' on 1403");

    // =========================================================================
    // Test 3: Selector Channel 2 Dual-Tape IPL (0x280 -> write "S360/50!" to
    //         0x281 -> Rewind 0x281 -> Read back -> echo on 1052 Console 0x01F).
    // =========================================================================
    reset_system();
    // AWS Block 1 on 0x280 at pos=0 (24B): IPL PSW IA=0x0400 + IPL CCW1 Read 64B -> 0x400
    tape0_img[0] = 8'd24; tape0_img[1] = 8'd0;
    tape0_img[2] = 8'd0;  tape0_img[3] = 8'd0;
    tape0_img[4] = 8'hA0; tape0_img[5] = 8'h00;
    tape0_img[6+6]  = 8'h04; tape0_img[6+7]  = 8'h00;
    tape0_img[6+8]  = 8'h02; tape0_img[6+9]  = 8'h00; tape0_img[6+10] = 8'h04; tape0_img[6+11] = 8'h00;
    tape0_img[6+12] = 8'h20; tape0_img[6+13] = 8'h00; tape0_img[6+14] = 8'h00; tape0_img[6+15] = 8'h48; // 72B

    // AWS Block 2 on 0x280 at pos=30 (72B):
    //   0x400: LA 1,0x420; ST 1,0x48; SIO 0x281 (Write 8B CC -> Rewind CC -> Read 8B -> 0x500); TIO loop
    //   0x414: LA 1,0x438; ST 1,0x48; SIO 0x01F (1052 Write+CR 8B from 0x500); self-loop
    //   0x420..0x43F: 4 CCWs; 0x440..0x447: "S360/50!" (E2 F3 F6 F0 61 F5 F0 5A)
    tape0_img[30] = 8'd72; tape0_img[31] = 8'd0;
    tape0_img[32] = 8'd24; tape0_img[33] = 8'd0;
    tape0_img[34] = 8'hA0; tape0_img[35] = 8'h00;
    {tape0_img[36+ 0], tape0_img[36+ 1], tape0_img[36+ 2], tape0_img[36+ 3]} = 32'h4110_0420;
    {tape0_img[36+ 4], tape0_img[36+ 5], tape0_img[36+ 6], tape0_img[36+ 7]} = 32'h5010_0048;
    {tape0_img[36+ 8], tape0_img[36+ 9], tape0_img[36+10], tape0_img[36+11]} = 32'h9C00_0281;
    {tape0_img[36+12], tape0_img[36+13], tape0_img[36+14], tape0_img[36+15]} = 32'h9D00_0281;
    {tape0_img[36+16], tape0_img[36+17], tape0_img[36+18], tape0_img[36+19]} = 32'h4720_040C;
    {tape0_img[36+20], tape0_img[36+21], tape0_img[36+22], tape0_img[36+23]} = 32'h4110_0438;
    {tape0_img[36+24], tape0_img[36+25], tape0_img[36+26], tape0_img[36+27]} = 32'h5010_0048;
    {tape0_img[36+28], tape0_img[36+29], tape0_img[36+30], tape0_img[36+31]} = 32'h9C00_001F;
    // Note: 0x420 is CCW0, so branch target self-loop needs to be BEFORE 0x420?
    // Wait: after SIO 0x01F at 0x41C, 0x420 would execute! Put self-loop at 0x420 and CCWs at 0x428..0x447, data at 0x448!
    // Update block len to 80 bytes (0x50).
    tape0_img[6+15] = 8'h50;
    tape0_img[30]   = 8'd80;
    {tape0_img[36+ 0], tape0_img[36+ 1], tape0_img[36+ 2], tape0_img[36+ 3]} = 32'h4110_0428; // LA 1,0x428
    {tape0_img[36+20], tape0_img[36+21], tape0_img[36+22], tape0_img[36+23]} = 32'h4110_0440; // LA 1,0x440
    {tape0_img[36+32], tape0_img[36+33], tape0_img[36+34], tape0_img[36+35]} = 32'h47F0_0420; // self-loop
    {tape0_img[36+36], tape0_img[36+37], tape0_img[36+38], tape0_img[36+39]} = 32'h0000_0000;
    // 0x428: 0x281 Write 8B from 0x448 (CC|SLI)
    {tape0_img[36+40], tape0_img[36+41], tape0_img[36+42], tape0_img[36+43]} = 32'h0100_0448;
    {tape0_img[36+44], tape0_img[36+45], tape0_img[36+46], tape0_img[36+47]} = 32'h6000_0008;
    // 0x430: 0x281 Rewind (0x07, CC|SLI)
    {tape0_img[36+48], tape0_img[36+49], tape0_img[36+50], tape0_img[36+51]} = 32'h0700_0000;
    {tape0_img[36+52], tape0_img[36+53], tape0_img[36+54], tape0_img[36+55]} = 32'h6000_0001;
    // 0x438: 0x281 Read 8B -> 0x015000 (upper core!, SLI)
    {tape0_img[36+56], tape0_img[36+57], tape0_img[36+58], tape0_img[36+59]} = 32'h0201_5000;
    {tape0_img[36+60], tape0_img[36+61], tape0_img[36+62], tape0_img[36+63]} = 32'h2000_0008;
    // 0x440: 0x01F 1052 Write+CR 8B from 0x015000 (SLI)
    {tape0_img[36+64], tape0_img[36+65], tape0_img[36+66], tape0_img[36+67]} = 32'h0901_5000;
    {tape0_img[36+68], tape0_img[36+69], tape0_img[36+70], tape0_img[36+71]} = 32'h2000_0008;
    // 0x448: "S360/50!"
    {tape0_img[36+72], tape0_img[36+73], tape0_img[36+74], tape0_img[36+75]} = 32'hE2F3_F6F0;
    {tape0_img[36+76], tape0_img[36+77], tape0_img[36+78], tape0_img[36+79]} = 32'h61F5_F05A;

    press_load(11'h280);
    repeat (2500) @(posedge clk);

    check(!lamp_load, "Model 50 Channel 2 Tape IPL from 0x280 completed");
    check(con_cap_len == 8, "Dual-tape program echoed 8 bytes on 1052 console");
    check({con_cap[0], con_cap[1], con_cap[2], con_cap[3]} === 32'hE2F3_F6F0 &&
          {con_cap[4], con_cap[5], con_cap[6], con_cap[7]} === 32'h61F5_F05A,
          "Dual-tape program read back 'S360/50!' from 0x281 and echoed on 1052");
    check(con_cr_seen, "1052 console Write+CR pulsed carriage return");

    // =========================================================================
    // Test 4: Card IPL (0x00C) -> 2540 Punch (0x00D) & failed IPL (0x299).
    // =========================================================================
    reset_system();
    push_card(
        32'h0000_0000, 32'h0000_0400,
        32'h0200_0400, 32'h2000_0020,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000
    );
    push_card(
        32'h4110_0410, 32'h5010_0048,
        32'h9C00_000D, 32'h47F0_040C,
        32'h0100_0418, 32'h2000_0004,
        32'hD4F5_F05A, 32'h0000_0000 // "M50!"
    );
    press_load(11'h00C);
    repeat (1200) @(posedge clk);
    check(!lamp_load, "Model 50 Card IPL from 0x00C completed");
    check(pch_done_seen && pch_cap_len == 4, "Card-IPL program punched 4-byte card on 0x00D");
    check({pch_cap[0], pch_cap[1], pch_cap[2], pch_cap[3]} === 32'hD4F5_F05A,
          "Punched card begins with 'M50!'");

    // Failed IPL on absent unit 0x299 must keep lamp_load=1 and lamp_system=0
    press_load(11'h299);
    repeat (100) @(posedge clk);
    check(lamp_load && !lamp_system, "Failed IPL on absent 0x299 retains LOAD lamp and halts");

    if (errors == 0) begin
      $display("IBM S360 MODEL 50 SYSTEM TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 MODEL 50 SYSTEM TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "model50 system testbench failures");
    end
  end

  initial begin
    #1_000_000;
    $display("FAIL: Model 50 system testbench watchdog timeout");
    $fatal(1, "timeout");
  end

endmodule
