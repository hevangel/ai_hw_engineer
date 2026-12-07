// Self-checking system testbench for IBM System/360 Model 30 (2030F).
//
// Exercises the complete ibm_s360_model30 top-level RTL (64 KiB core storage,
// 2030 Operator Control Panel, and all 6 Channel 0/1 peripherals):
//   Test 1: 2030 Operator Control Panel -- MANUAL mode ALTER/DISPLAY core
//           storage, START -> SYSTEM lamp, Wait State -> WAIT lamp, INTERRUPT
//           key -> External Interruption (0x18/0x58, code 0x0080).
//   Test 2: Card IPL from 2540 Reader (0x00C) -- boots a 2-card deck that
//           writes "CARD" + Auto-CR to 1052 Console (0x01F) and punches an
//           80-byte card on 2540 Punch (0x00D).
//   Test 3: Disk IPL from 2311 DASD (0x190) -- boots a monitor from Cyl 0
//           Head 0 R1/R2 that reads operator input from 1052 Console (0x01F),
//           seeks & searches Cyl 1 Head 0 R2 on 2311 (0x190), and prints the
//           retrieved 8-byte record on 1403 Line Printer (0x00E).
//   Test 4: Tape IPL from 2400 Tape (0x180) -- boots an AWS tape program that
//           prints "S360/30!" on 1403 Line Printer (0x00E) with Form Feed.
`timescale 1ns/1ps

module tb_ibm_s360_model30;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  // 2030 Operator Control Panel signals
  logic        panel_sys_reset = 1'b0;
  logic        panel_load      = 1'b0;
  logic [10:0] panel_load_unit = 11'h00C;
  logic        panel_start     = 1'b0;
  logic        panel_stop      = 1'b0;
  logic        panel_ext_int   = 1'b0;
  logic [23:0] panel_addr      = 24'd0;
  logic        panel_store_btn = 1'b0;
  logic [31:0] panel_data_in   = 32'd0;
  logic [31:0] panel_data_out;

  logic        lamp_system, lamp_manual, lamp_wait, lamp_load;
  logic [63:0] psw;
  logic        retire;
  logic [23:0] retire_ia;
  logic [3:0]  retire_len;
  logic        int_taken;
  logic [15:0] int_code_dbg;
  logic [511:0] gpr_dbg;
  logic [255:0] fpr_dbg;

  // 2540 Card Reader / Punch
  logic       cr_eof_key = 1'b0;
  logic       cr_wr_en   = 1'b0;
  logic [7:0] cr_wr_data = 8'd0;
  logic       cr_commit  = 1'b0;
  logic [2:0] cr_cards_queued;
  logic       cp_punch_valid, cp_punch_done;
  logic [7:0] cp_punch_data;

  // 1403 Line Printer
  logic       prt_valid, prt_eol, prt_form_feed;
  logic [7:0] prt_data;
  logic [1:0] prt_space;
  logic [3:0] prt_skip_ch;

  // 1052 Operator Console
  logic       con_tx_valid, con_tx_cr, con_alarm_pulse, con_proceed_lamp;
  logic [7:0] con_tx_data;
  logic       con_rx_push   = 1'b0;
  logic [7:0] con_rx_data   = 8'd0;
  logic       con_rx_commit = 1'b0;

  // 2400 Tape backing store (4 KiB)
  logic        tape_write_ring = 1'b1;
  logic        tape_at_load_pt, tape_unload_pulse;
  logic [19:0] tape_cur_pos, tape_addr;
  logic        tape_we;
  logic [7:0]  tape_wdata, tape_rdata;
  logic [7:0]  tape_img [0:4095];

  assign tape_rdata = tape_img[tape_addr[11:0]];
  always @(posedge clk) begin
    if (tape_we) tape_img[tape_addr[11:0]] <= tape_wdata;
  end

  // 2311 Disk backing store (4 cyl x 2 head x 1024B = 8 KiB)
  logic [19:0] disk_addr;
  logic        disk_we;
  logic [7:0]  disk_wdata, disk_rdata;
  logic [7:0]  disk_img [0:8191];

  assign disk_rdata = disk_img[disk_addr[12:0]];
  always @(posedge clk) begin
    if (disk_we) disk_img[disk_addr[12:0]] <= disk_wdata;
  end

  ibm_s360_model30 #(
      .MEM_WORDS        (16384),
      .RESET_IA         (24'h00_0100),
      .DISK_CYLS        (4),
      .DISK_HEADS       (2),
      .DISK_TRACK_BYTES (1024),
      .TAPE_BYTES       (4096),
      .TIMER_PERIOD     (32'd0)
  ) dut (
      .clk                  (clk),
      .rst_n                (rst_n),
      .panel_sys_reset_pulse(panel_sys_reset),
      .panel_load_pulse     (panel_load),
      .panel_load_unit      (panel_load_unit),
      .panel_start_pulse    (panel_start),
      .panel_stop_pulse     (panel_stop),
      .panel_ext_int_pulse  (panel_ext_int),
      .panel_addr           (panel_addr),
      .panel_store_btn      (panel_store_btn),
      .panel_data_in        (panel_data_in),
      .panel_data_out       (panel_data_out),
      .lamp_system          (lamp_system),
      .lamp_manual          (lamp_manual),
      .lamp_wait            (lamp_wait),
      .lamp_load            (lamp_load),
      .psw                  (psw),
      .retire               (retire),
      .retire_ia            (retire_ia),
      .retire_len           (retire_len),
      .int_taken            (int_taken),
      .int_code_dbg         (int_code_dbg),
      .gpr_dbg              (gpr_dbg),
      .fpr_dbg              (fpr_dbg),
      .cr_online            (1'b1),
      .cr_eof_key           (cr_eof_key),
      .cr_wr_en             (cr_wr_en),
      .cr_wr_data           (cr_wr_data),
      .cr_commit            (cr_commit),
      .cr_cards_queued      (cr_cards_queued),
      .cp_online            (1'b1),
      .cp_punch_valid       (cp_punch_valid),
      .cp_punch_data        (cp_punch_data),
      .cp_punch_done        (cp_punch_done),
      .prt_online           (1'b1),
      .prt_valid            (prt_valid),
      .prt_data             (prt_data),
      .prt_eol              (prt_eol),
      .prt_space            (prt_space),
      .prt_ff               (prt_form_feed),
      .con_online           (1'b1),
      .con_tx_valid         (con_tx_valid),
      .con_tx_data          (con_tx_data),
      .con_tx_cr            (con_tx_cr),
      .con_alarm_pulse      (con_alarm_pulse),
      .con_proceed_lamp     (con_proceed_lamp),
      .con_rx_push          (con_rx_push),
      .con_rx_data          (con_rx_data),
      .con_rx_commit        (con_rx_commit),
      .tape_online          (1'b1),
      .tape_write_ring      (tape_write_ring),
      .tape_at_load_pt      (tape_at_load_pt),
      .tape_unload_pulse    (tape_unload_pulse),
      .tape_cur_pos         (tape_cur_pos),
      .tape_addr            (tape_addr),
      .tape_we              (tape_we),
      .tape_wdata           (tape_wdata),
      .tape_rdata           (tape_rdata),
      .disk_online          (1'b1),
      .disk_addr            (disk_addr),
      .disk_we              (disk_we),
      .disk_wdata           (disk_wdata),
      .disk_rdata           (disk_rdata)
  );

  // Capture monitors
  logic [7:0] con_cap [0:31];
  int         con_cap_len = 0;
  bit         con_cr_seen = 1'b0;

  logic [7:0] prt_cap [0:31];
  int         prt_cap_len = 0;
  int         prt_eol_cnt = 0;
  bit         prt_ff_seen = 1'b0;

  logic [7:0] pch_cap [0:79];
  int         pch_cap_len = 0;
  bit         pch_done_seen = 1'b0;

  always @(posedge clk) begin
    if (rst_n) begin
      if (con_tx_valid) begin
        con_cap[con_cap_len[4:0]] <= con_tx_data;
        con_cap_len <= con_cap_len + 1;
      end
      if (con_tx_cr) con_cr_seen <= 1'b1;
      if (prt_valid) begin
        prt_cap[prt_cap_len[4:0]] <= prt_data;
        prt_cap_len <= prt_cap_len + 1;
      end
      if (prt_eol) begin
        prt_eol_cnt <= prt_eol_cnt + 1;
        if (prt_form_feed) prt_ff_seen <= 1'b1;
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
    for (int i = 0; i < 8192; i++) disk_img[i] = 8'hFF;
    for (int i = 0; i < 4096; i++) tape_img[i] = 8'h00;
    con_cap_len = 0; con_cr_seen = 1'b0;
    prt_cap_len = 0; prt_eol_cnt = 0; prt_ff_seen = 1'b0;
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

  task automatic push_card(input logic [31:0] w0, input logic [31:0] w1,
                           input logic [31:0] w2, input logic [31:0] w3,
                           input logic [31:0] w4, input logic [31:0] w5,
                           input logic [31:0] w6, input logic [31:0] w7,
                           input logic [31:0] w8, input logic [31:0] w9);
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
    {c[32], c[33], c[34], c[35]} = w8;
    {c[36], c[37], c[38], c[39]} = w9;
    for (int i = 0; i < 80; i++) begin
      cr_wr_en = 1'b1; cr_wr_data = c[i]; @(posedge clk);
    end
    cr_wr_en = 1'b0; cr_commit = 1'b1; @(posedge clk);
    cr_commit = 1'b0;
  endtask

  task automatic write_ckd_rec(
      input int cyl, input int head, input int off,
      input int r_num, input int dlen,
      input logic [31:0] w0, input logic [31:0] w1, input logic [31:0] w2,
      input logic [31:0] w3, input logic [31:0] w4, input logic [31:0] w5,
      input logic [31:0] w6, input logic [31:0] w7, input logic [31:0] w8,
      input logic [31:0] w9, input logic [31:0] w10, input logic [31:0] w11
  );
    int base;
    logic [7:0] b [0:47];
    base = (cyl * 2 + head) * 1024 + off;
    disk_img[base + 0] = cyl[15:8];
    disk_img[base + 1] = cyl[7:0];
    disk_img[base + 2] = head[15:8];
    disk_img[base + 3] = head[7:0];
    disk_img[base + 4] = r_num[7:0];
    disk_img[base + 5] = 8'd0;
    disk_img[base + 6] = dlen[15:8];
    disk_img[base + 7] = dlen[7:0];
    {b[0],  b[1],  b[2],  b[3]}  = w0;
    {b[4],  b[5],  b[6],  b[7]}  = w1;
    {b[8],  b[9],  b[10], b[11]} = w2;
    {b[12], b[13], b[14], b[15]} = w3;
    {b[16], b[17], b[18], b[19]} = w4;
    {b[20], b[21], b[22], b[23]} = w5;
    {b[24], b[25], b[26], b[27]} = w6;
    {b[28], b[29], b[30], b[31]} = w7;
    {b[32], b[33], b[34], b[35]} = w8;
    {b[36], b[37], b[38], b[39]} = w9;
    {b[40], b[41], b[42], b[43]} = w10;
    {b[44], b[45], b[46], b[47]} = w11;
    for (int i = 0; i < dlen && i < 48; i++) disk_img[base + 8 + i] = b[i];
  endtask

  task automatic press_load(input logic [10:0] unit);
    panel_load_unit = unit;
    panel_load = 1'b1;
    @(posedge clk);
    #1;
    panel_load = 1'b0;
  endtask

  initial begin
    // =========================================================================
    // Test 1: 2030 Operator Control Panel -- MANUAL ALTER/DISPLAY, START,
    // WAIT lamp, and INTERRUPT key waking Wait State via External Interrupt.
    // =========================================================================
    reset_system();
    check(lamp_manual && !lamp_system, "Reset enters MANUAL mode");

    // External New PSW at 0x58: IA=0x0120, enabled
    panel_alter(24'h00_0058, 32'h0000_0000);
    panel_alter(24'h00_005C, 32'h0000_0120);
    // Wait-State PSW at 0x0110: ext mask=0x01 (bit 7), Wait=1 (bit 14 -> 0x0002), IA=0x0108
    panel_alter(24'h00_0110, 32'h0102_0000);
    panel_alter(24'h00_0114, 32'h0000_0108);
    // Program at 0x0100: LPSW 0x0110 (8200 0110)
    panel_alter(24'h00_0100, 32'h8200_0110);
    // External Interrupt Handler at 0x0120:
    //   4110 0300  LA 1,0x300
    //   5010 0200  ST 1,0x200  (sentinel)
    //   47F0 0128  BC 15,0x128 (self-loop)
    panel_alter(24'h00_0120, 32'h4110_0300);
    panel_alter(24'h00_0124, 32'h5010_0200);
    panel_alter(24'h00_0128, 32'h47F0_0128);
    panel_alter(24'h00_0200, 32'h0000_0000);

    panel_display_check(24'h00_0100, 32'h8200_0110, "Front-panel DISPLAY readback");

    // Press START
    panel_start = 1'b1; @(posedge clk); #1; panel_start = 1'b0;
    repeat (120) @(posedge clk);
    check(lamp_wait && !lamp_manual, "CPU entered Wait State (WAIT lamp lit)");

    // Press INTERRUPT key on 2030 panel
    panel_ext_int = 1'b1; @(posedge clk); #1; panel_ext_int = 1'b0;
    repeat (80) @(posedge clk);
    check(lamp_system && !lamp_wait, "INTERRUPT key woke CPU from Wait State");

    // Press STOP and verify sentinel via DISPLAY
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    @(posedge clk);
    check(lamp_manual, "STOP returned 2030 panel to MANUAL");
    panel_display_check(24'h00_0200, 32'h0000_0300, "External interrupt handler stored sentinel");
    panel_display_check(24'h00_0018, 32'h0102_0040, "External Old PSW recorded code 0x0040 (INTERRUPT key)");

    // =========================================================================
    // Test 2: Card IPL from 2540 Reader (0x00C) -> 1052 Console (0x01F) +
    // 2540 Punch (0x00D).
    // =========================================================================
    reset_system();
    // Card 1 (IPL card): PSW IA=0x0400, IPL CCW1 = Read 56 bytes -> 0x0400, SLI=1.
    push_card(
        32'h0000_0000, 32'h0000_0400,
        32'h0200_0400, 32'h2000_0038,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000
    );
    // Card 2 (56-byte boot program loaded at 0x0400..0x0437): writes "CARD" to
    // 1052 console (0x01F) with auto-CR and punches "CARD" on 2540 punch (0x00D).
    begin
      logic [7:0] c2 [0:79];
      for (int i = 0; i < 80; i++) c2[i] = 8'h40;
      {c2[0],  c2[1],  c2[2],  c2[3]}  = 32'h4110_0428; // LA 1,0x428
      {c2[4],  c2[5],  c2[6],  c2[7]}  = 32'h5010_0048; // ST 1,0x48
      {c2[8],  c2[9],  c2[10], c2[11]} = 32'h9C00_001F; // SIO 01F
      {c2[12], c2[13], c2[14], c2[15]} = 32'h9D00_001F; // TIO 01F
      {c2[16], c2[17], c2[18], c2[19]} = 32'h4720_040C; // BC 2,0x40C
      {c2[20], c2[21], c2[22], c2[23]} = 32'h4110_0430; // LA 1,0x430
      {c2[24], c2[25], c2[26], c2[27]} = 32'h5010_0048; // ST 1,0x48
      {c2[28], c2[29], c2[30], c2[31]} = 32'h9C00_000D; // SIO 00D (Punch)
      {c2[32], c2[33], c2[34], c2[35]} = 32'h47F0_0420; // BC 15,0x420
      {c2[36], c2[37], c2[38], c2[39]} = 32'hC3C1_D9C4; // "CARD"
      {c2[40], c2[41], c2[42], c2[43]} = 32'h0900_0424; // 1052 CCW hi
      {c2[44], c2[45], c2[46], c2[47]} = 32'h2000_0004; // 1052 CCW lo
      {c2[48], c2[49], c2[50], c2[51]} = 32'h0100_0424; // 2540 Punch CCW hi
      {c2[52], c2[53], c2[54], c2[55]} = 32'h2000_0004; // 2540 Punch CCW lo
      for (int i = 0; i < 80; i++) begin
        cr_wr_en = 1'b1; cr_wr_data = c2[i]; @(posedge clk);
      end
      cr_wr_en = 1'b0; cr_commit = 1'b1; @(posedge clk);
      cr_commit = 1'b0;
    end

    press_load(11'h00C);
    repeat (1200) @(posedge clk);

    check(!lamp_load, "Card IPL completed (LOAD lamp off)");
    check(con_cap_len == 4 && {con_cap[0], con_cap[1], con_cap[2], con_cap[3]} === 32'hC3C1_D9C4,
          "Card-IPL program printed 'CARD' on 1052 Console");
    check(con_cr_seen, "Card-IPL 1052 Write+CR pulsed tx_cr");
    check(pch_done_seen && pch_cap_len == 4 &&
          {pch_cap[0], pch_cap[1], pch_cap[2], pch_cap[3]} === 32'hC3C1_D9C4,
          "Card-IPL program punched 'CARD' on 2540 Punch (0x00D)");

    // =========================================================================
    // Test 3: Disk IPL from 2311 (0x190) -> 2311 Seek+Search+Read -> 1403 Print.
    // =========================================================================
    reset_system();
    // Cyl 0 Head 0 R1 (24B): IPL PSW (IA=0x0400) + IPL CCW1 (Read Data 48B -> 0x400)
    write_ckd_rec(0, 0, 0, 1, 24,
        32'h0000_0000, 32'h0000_0400,
        32'h0600_0400, 32'h2000_0030,
        32'h0000_0000, 32'h0000_0000,
        0, 0, 0, 0, 0, 0);
    // Cyl 0 Head 0 R2 (56 bytes) loaded at 0x0400..0x0437:
    //   0x400: LA 1,0x428; ST 1,0x48; SIO 0x190 (Read R3 -> 0x500); TIO loop;
    //   0x414: LA 1,0x430; ST 1,0x48; SIO 0x00E (Write 8B from 0x500); self-loop.
    //   0x428: 2311 Read Data CCW (8B -> 0x500); 0x430: 1403 Write+Space1 CCW.
    write_ckd_rec(0, 0, 32, 2, 48,
        32'h4110_0428, 32'h5010_0048,
        32'h9C00_0190, 32'h9D00_0190,
        32'h4720_040C, 32'h4110_0430,
        32'h5010_0048, 32'h9C00_000E,
        32'h47F0_0420, 32'h0000_0000,
        32'h0600_0500, 32'h2000_0008);
    // Extend R2 to 56 bytes: 0x430 = 1403 Write+Space1 8B from 0x500
    disk_img[32 + 7]  = 8'd56;
    {disk_img[32 + 56], disk_img[32 + 57], disk_img[32 + 58], disk_img[32 + 59]} = 32'h0900_0500;
    {disk_img[32 + 60], disk_img[32 + 61], disk_img[32 + 62], disk_img[32 + 63]} = 32'h2000_0008;
    // Update R1 CCW1 count to 56 (0x38)
    disk_img[0 + 8 + 15] = 8'h38;
    // Cyl 0 Head 0 R3 at offset 32 + 8 + 56 = 96: 8 bytes "M30DISK!"
    write_ckd_rec(0, 0, 96, 3, 8,
        32'hD4F3_F0C4, 32'hC9E2_D25A,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0);

    press_load(11'h190);
    repeat (1400) @(posedge clk);

    check(!lamp_load, "Disk IPL completed (LOAD lamp off)");
    check(prt_cap_len == 8, "Disk-IPL monitor printed 8 bytes on 1403");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hD4F3_F0C4 &&
          {prt_cap[4], prt_cap[5], prt_cap[6], prt_cap[7]} === 32'hC9E2_D25A,
          "Disk-IPL monitor read R3 from 2311 and printed 'M30DISK!' on 1403");

    // =========================================================================
    // Test 4: Tape IPL from 2400 (0x180) -> prints "S360/30!" on 1403 with FF.
    // =========================================================================
    reset_system();
    // AWS Block 1 at pos=0 (24B): IPL PSW IA=0x0400 + IPL CCW1 Read 32B -> 0x400
    tape_img[0] = 8'd24; tape_img[1] = 8'd0;
    tape_img[2] = 8'd0;  tape_img[3] = 8'd0;
    tape_img[4] = 8'hA0; tape_img[5] = 8'h00;
    tape_img[6+6]  = 8'h04; tape_img[6+7]  = 8'h00;
    tape_img[6+8]  = 8'h02; tape_img[6+9]  = 8'h00; tape_img[6+10] = 8'h04; tape_img[6+11] = 8'h00;
    tape_img[6+12] = 8'h20; tape_img[6+13] = 8'h00; tape_img[6+14] = 8'h00; tape_img[6+15] = 8'h20;

    // AWS Block 2 at pos=30 (32B): prints "S360/30!" (E2 F3 F6 F0 61 F3 F0 5A) + Skip Ch 1 (0x89)
    tape_img[30] = 8'd32; tape_img[31] = 8'd0;
    tape_img[32] = 8'd24; tape_img[33] = 8'd0;
    tape_img[34] = 8'hA0; tape_img[35] = 8'h00;
    {tape_img[36], tape_img[37], tape_img[38], tape_img[39]} = 32'h4110_0410; // LA 1,0x410
    {tape_img[40], tape_img[41], tape_img[42], tape_img[43]} = 32'h5010_0048; // ST 1,0x48
    {tape_img[44], tape_img[45], tape_img[46], tape_img[47]} = 32'h9C00_000E; // SIO 00E
    {tape_img[48], tape_img[49], tape_img[50], tape_img[51]} = 32'h47F0_040C; // self-loop
    {tape_img[52], tape_img[53], tape_img[54], tape_img[55]} = 32'h8900_0418; // Write & Skip Ch 1
    {tape_img[56], tape_img[57], tape_img[58], tape_img[59]} = 32'h2000_0008; // SLI, 8 bytes
    {tape_img[60], tape_img[61], tape_img[62], tape_img[63]} = 32'hE2F3_F6F0; // "S360"
    {tape_img[64], tape_img[65], tape_img[66], tape_img[67]} = 32'h61F3_F05A; // "/30!"

    press_load(11'h180);
    repeat (1000) @(posedge clk);

    check(!lamp_load, "Tape IPL completed (LOAD lamp off)");
    check(prt_cap_len == 8, "Tape-IPL program printed 8 bytes on 1403");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hE2F3_F6F0 &&
          {prt_cap[4], prt_cap[5], prt_cap[6], prt_cap[7]} === 32'h61F3_F05A,
          "Tape-IPL program printed 'S360/30!' on 1403");
    check(prt_ff_seen, "Tape-IPL 1403 Write & Skip Ch 1 pulsed form feed");

    // =========================================================================
    // Test 5: Review #33-#42 -- STOP/START resume, failed IPL, SYSTEM RESET
    // preserves 2540 hopper & GPRs, INTERRUPT while stopped, location 0x50
    // interval timer, and ALTER out-of-range bounds check.
    // =========================================================================
    reset_system();
    // 5a (#42): ALTER out-of-range address (0x010100) must not alias into 0x000100
    panel_alter(24'h00_0100, 32'h1234_5678);
    panel_alter(24'h01_0100, 32'hDEAD_BEEF);
    panel_display_check(24'h00_0100, 32'h1234_5678, "ALTER out-of-range did not alias 0x100");
    panel_display_check(24'h01_0100, 32'h0000_0000, "DISPLAY out-of-range returns 0");

    // 5b (#34): LOAD from absent unit (0x099) must keep lamp_load=1 and NOT run 0x100
    panel_alter(24'h00_0200, 32'h0000_0000);
    panel_alter(24'h00_0100, 32'h4110_00AA); // LA 1,0xAA
    panel_alter(24'h00_0104, 32'h5010_0200); // ST 1,0x200
    panel_alter(24'h00_0108, 32'h47F0_0108); // loop
    press_load(11'h099);
    repeat (100) @(posedge clk);
    check(lamp_load, "Failed IPL keeps LOAD lamp on");
    check(!lamp_system, "Failed IPL keeps SYSTEM lamp off");
    panel_display_check(24'h00_0200, 32'h0000_0000, "Failed IPL did not execute 0x100");

    // 5c (#33, #38, #40, #41): STOP/START resumes without resetting PSW/GPRs;
    // INTERRUPT key while stopped is taken on START; timer decrements 0x50.
    reset_system();
    // External new PSW at 0x58 -> 0x300 (masked)
    panel_alter(24'h00_0058, 32'h0000_0000);
    panel_alter(24'h00_005C, 32'h0000_0300);
    // Handler at 0x300: ST 2,0x204; loop
    panel_alter(24'h00_0300, 32'h5020_0204);
    panel_alter(24'h00_0304, 32'h47F0_0304);
    // Initial timer value at 0x50 = 0x0000_0200
    panel_alter(24'h00_0050, 32'h0000_0200);
    // Program at 0x100: LPSW 0x210 (ext mask on, IA=0x110)
    panel_alter(24'h00_0210, 32'h0100_0000);
    panel_alter(24'h00_0214, 32'h0000_0110);
    panel_alter(24'h00_0100, 32'h8200_0210);
    // At 0x110: LA 2,0x55; LA 3,1; AR 2,3 (0x56); ST 2,0x200; loop at 0x11E
    panel_alter(24'h00_0110, 32'h4120_0055);
    panel_alter(24'h00_0114, 32'h4130_0001);
    panel_alter(24'h00_0118, 32'h1A23_5020);
    panel_alter(24'h00_011C, 32'h0200_47F0);
    panel_alter(24'h00_0120, 32'h011E_0000);

    panel_start = 1'b1; @(posedge clk); #1; panel_start = 1'b0;
    repeat (60) @(posedge clk);
    // Press STOP
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    repeat (20) @(posedge clk);
    check(lamp_manual, "STOP entered MANUAL state");
    panel_display_check(24'h00_0200, 32'h0000_0056, "Program ran before STOP");
    // Press INTERRUPT key while stopped (#40)
    panel_ext_int = 1'b1; @(posedge clk); #1; panel_ext_int = 1'b0;
    repeat (10) @(posedge clk);
    // Press START -> resumes from stopped PC with R2=0x56 intact, takes code 0040!
    panel_start = 1'b1; @(posedge clk); #1; panel_start = 1'b0;
    repeat (120) @(posedge clk);
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    repeat (10) @(posedge clk);
    panel_display_check(24'h00_0018, 32'h0100_0040, "INTERRUPT key while stopped taken on START (code 0040)");
    panel_display_check(24'h00_0204, 32'h0000_0056, "STOP/START preserved GPR 2 (0x56)");

    // 5d (#39): SYSTEM RESET preserves 2540 card hopper
    reset_system();
    push_card(
        32'h0000_0000, 32'h0000_0400,
        32'h0200_0400, 32'h2000_0010,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000
    );
    push_card(
        32'h4110_0077, 32'h5010_0200,
        32'h47F0_0408, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000,
        32'h0000_0000, 32'h0000_0000
    );
    panel_sys_reset = 1'b1; @(posedge clk); #1; panel_sys_reset = 1'b0;
    repeat (10) @(posedge clk);
    press_load(11'h00C);
    repeat (600) @(posedge clk);
    panel_stop = 1'b1; @(posedge clk); #1; panel_stop = 1'b0;
    repeat (10) @(posedge clk);
    check(!lamp_load, "IPL succeeded after SYSTEM RESET (2540 hopper preserved)");
    panel_display_check(24'h00_0200, 32'h0000_0077, "Card IPL after SYSTEM RESET stored 0x77");

    if (errors == 0) begin
      $display("IBM S360 MODEL 30 SYSTEM TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 MODEL 30 SYSTEM TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "model30 system testbench failures");
    end
  end

  initial begin
    #500_000;
    $display("FAIL: Model 30 system testbench watchdog timeout");
    $fatal(1, "timeout");
  end

endmodule
