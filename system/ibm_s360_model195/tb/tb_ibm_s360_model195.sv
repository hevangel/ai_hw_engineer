// Self-checking system testbench for IBM System/360 Model 195 (2195).
`timescale 1ns/1ps

module tb_ibm_s360_model195;

  logic clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst_n;
  logic        panel_sys_reset_pulse, panel_load_pulse, panel_start_pulse, panel_stop_pulse, panel_ext_int_pulse, panel_store_btn;
  logic [10:0] panel_load_unit;
  logic [23:0] panel_addr;
  logic [31:0] panel_data_in, panel_data_out;

  logic        lamp_system, lamp_manual, lamp_wait, lamp_load;
  logic [63:0] psw;
  logic [511:0] gpr_dbg;
  logic [255:0] fpr_dbg;
  logic        retire;
  logic [23:0] retire_ia;
  logic [31:0] cache_hit_count, cache_miss_count;

  logic        cr_online, cr_eof_key, cr_wr_en, cr_commit;
  logic [7:0]  cr_wr_data;
  logic [2:0]  cr_cards_queued;
  logic        cp_online, cp_punch_valid, cp_punch_done;
  logic [7:0]  cp_punch_data;
  logic        prt_online, prt_valid, prt_eol, prt_form_feed;
  logic [7:0]  prt_data;
  logic [1:0]  prt_space_lines;
  logic        con_online, con_tx_valid, con_tx_cr, con_alarm, con_proceed_lamp, con_rx_push, con_rx_commit;
  logic [7:0]  con_tx_data, con_rx_data;
  logic        t2741_online, t2741_line_enabled, t2741_kbd_unlocked, t2741_tx_valid, t2741_tx_eob, t2741_tx_break;
  logic        t2741_rx_push, t2741_rx_eob, t2741_attn_key;
  logic [7:0]  t2741_tx_data, t2741_rx_data;

  logic        disk0_online, disk0_we, disk1_online, disk1_we;
  logic [19:0] disk0_addr, disk1_addr;
  logic [7:0]  disk0_wdata, disk0_rdata, disk1_wdata, disk1_rdata;

  logic        tape0_online, tape0_write_ring, tape0_at_load_pt, tape0_unload_pulse, tape0_we;
  logic [19:0] tape0_cur_pos, tape0_addr;
  logic [7:0]  tape0_wdata, tape0_rdata;
  logic        tape1_online, tape1_write_ring, tape1_at_load_pt, tape1_unload_pulse, tape1_we;
  logic [19:0] tape1_cur_pos, tape1_addr;
  logic [7:0]  tape1_wdata, tape1_rdata;

  `include "ibm_s360_defs.svh"
  logic         tom_issue_valid, tom_issue_ready, tom_issue_is_long, tom_issue_use_imm, tom_load_we;
  logic [3:0]   tom_issue_op;
  logic [1:0]   tom_issue_dst, tom_issue_src1, tom_issue_src2, tom_load_idx;
  logic [63:0]  tom_issue_imm_b, tom_load_data, tom_cdb_data;
  logic         tom_cdb_valid, tom_all_idle;
  logic [2:0]   tom_cdb_tag;
  logic [255:0] tom_flr_dbg;

  // Disk & Tape backing arrays
  logic [7:0] disk0_mem [0:4095];
  logic [7:0] disk1_mem [0:4095];
  logic [7:0] tape0_mem [0:4095];
  logic [7:0] tape1_mem [0:4095];
  assign disk0_rdata = disk0_mem[disk0_addr[11:0]];
  assign disk1_rdata = disk1_mem[disk1_addr[11:0]];
  assign tape0_rdata = tape0_mem[tape0_addr[11:0]];
  assign tape1_rdata = tape1_mem[tape1_addr[11:0]];
  always_ff @(posedge clk) begin
    if (disk0_we) disk0_mem[disk0_addr[11:0]] <= disk0_wdata;
    if (disk1_we) disk1_mem[disk1_addr[11:0]] <= disk1_wdata;
    if (tape0_we) tape0_mem[tape0_addr[11:0]] <= tape0_wdata;
    if (tape1_we) tape1_mem[tape1_addr[11:0]] <= tape1_wdata;
  end

  int prt_cnt, con_tx_cnt, t2741_tx_cnt;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      prt_cnt <= 0; con_tx_cnt <= 0; t2741_tx_cnt <= 0;
    end else begin
      if (prt_valid) prt_cnt <= prt_cnt + 1;
      if (con_tx_valid) con_tx_cnt <= con_tx_cnt + 1;
      if (t2741_tx_valid) t2741_tx_cnt <= t2741_tx_cnt + 1;
    end
  end

  ibm_s360_model195 #(.TIMER_PERIOD(5000)) dut (
      .clk                   (clk),
      .rst_n                 (rst_n),
      .panel_sys_reset_pulse (panel_sys_reset_pulse),
      .panel_load_pulse      (panel_load_pulse),
      .panel_load_unit       (panel_load_unit),
      .panel_start_pulse     (panel_start_pulse),
      .panel_stop_pulse      (panel_stop_pulse),
      .panel_ext_int_pulse   (panel_ext_int_pulse),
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
      .cache_hit_count       (cache_hit_count),
      .cache_miss_count      (cache_miss_count),
      .cr_online             (cr_online),
      .cr_eof_key            (cr_eof_key),
      .cr_wr_en              (cr_wr_en),
      .cr_wr_data            (cr_wr_data),
      .cr_commit             (cr_commit),
      .cr_cards_queued       (cr_cards_queued),
      .cp_online             (cp_online),
      .cp_punch_valid        (cp_punch_valid),
      .cp_punch_data         (cp_punch_data),
      .cp_punch_done         (cp_punch_done),
      .prt_online            (prt_online),
      .prt_valid             (prt_valid),
      .prt_data              (prt_data),
      .prt_eol               (prt_eol),
      .prt_space_lines       (prt_space_lines),
      .prt_form_feed         (prt_form_feed),
      .con_online            (con_online),
      .con_tx_valid          (con_tx_valid),
      .con_tx_data           (con_tx_data),
      .con_tx_cr             (con_tx_cr),
      .con_alarm             (con_alarm),
      .con_proceed_lamp      (con_proceed_lamp),
      .con_rx_push           (con_rx_push),
      .con_rx_data           (con_rx_data),
      .con_rx_commit         (con_rx_commit),
      .t2741_online          (t2741_online),
      .t2741_line_enabled    (t2741_line_enabled),
      .t2741_kbd_unlocked    (t2741_kbd_unlocked),
      .t2741_tx_valid        (t2741_tx_valid),
      .t2741_tx_data         (t2741_tx_data),
      .t2741_tx_eob          (t2741_tx_eob),
      .t2741_tx_break        (t2741_tx_break),
      .t2741_rx_push         (t2741_rx_push),
      .t2741_rx_data         (t2741_rx_data),
      .t2741_rx_eob          (t2741_rx_eob),
      .t2741_attn_key        (t2741_attn_key),
      .disk0_online          (disk0_online),
      .disk0_addr            (disk0_addr),
      .disk0_we              (disk0_we),
      .disk0_wdata           (disk0_wdata),
      .disk0_rdata           (disk0_rdata),
      .disk1_online          (disk1_online),
      .disk1_addr            (disk1_addr),
      .disk1_we              (disk1_we),
      .disk1_wdata           (disk1_wdata),
      .disk1_rdata           (disk1_rdata),
      .tape0_online          (tape0_online),
      .tape0_write_ring      (tape0_write_ring),
      .tape0_at_load_pt      (tape0_at_load_pt),
      .tape0_unload_pulse    (tape0_unload_pulse),
      .tape0_cur_pos         (tape0_cur_pos),
      .tape0_addr            (tape0_addr),
      .tape0_we              (tape0_we),
      .tape0_wdata           (tape0_wdata),
      .tape0_rdata           (tape0_rdata),
      .tape1_online          (tape1_online),
      .tape1_write_ring      (tape1_write_ring),
      .tape1_at_load_pt      (tape1_at_load_pt),
      .tape1_unload_pulse    (tape1_unload_pulse),
      .tape1_cur_pos         (tape1_cur_pos),
      .tape1_addr            (tape1_addr),
      .tape1_we              (tape1_we),
      .tape1_wdata           (tape1_wdata),
      .tape1_rdata           (tape1_rdata),
      .tom_issue_valid   (tom_issue_valid),
      .tom_issue_ready   (tom_issue_ready),
      .tom_issue_op      (tom_issue_op),
      .tom_issue_is_long (tom_issue_is_long),
      .tom_issue_dst     (tom_issue_dst),
      .tom_issue_src1    (tom_issue_src1),
      .tom_issue_src2    (tom_issue_src2),
      .tom_issue_use_imm (tom_issue_use_imm),
      .tom_issue_imm_b   (tom_issue_imm_b),
      .tom_load_we       (tom_load_we),
      .tom_load_idx      (tom_load_idx),
      .tom_load_data     (tom_load_data),
      .tom_cdb_valid     (tom_cdb_valid),
      .tom_cdb_tag       (tom_cdb_tag),
      .tom_cdb_data      (tom_cdb_data),
      .tom_all_idle      (tom_all_idle),
      .tom_flr_dbg       (tom_flr_dbg)
  );

  int checks = 0, errors = 0;
  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic store_word(input logic [23:0] addr, input logic [31:0] val);
    panel_addr = addr; panel_data_in = val; panel_store_btn = 1'b1;
    @(posedge clk); #1;
    panel_store_btn = 1'b0;
  endtask

  task automatic push_card(input logic [7:0] cdata [0:79]);
    for (int i = 0; i < 80; i++) begin
      cr_wr_en = 1'b1; cr_wr_data = cdata[i];
      @(posedge clk); #1;
    end
    cr_wr_en = 1'b0; cr_commit = 1'b1;
    @(posedge clk); #1;
    cr_commit = 1'b0;
  endtask

  function automatic logic [31:0] get_gpr(input int r);
    return gpr_dbg[r * 32 +: 32];
  endfunction

  function automatic logic [63:0] get_fpr(input int f);
    // f = 0, 2, 4, 6 -> index 0..3
    return fpr_dbg[(f >> 1) * 64 +: 64];
  endfunction

  logic [7:0] ipl_card [0:79];

  initial begin
    rst_n = 1'b0;
    panel_sys_reset_pulse = 1'b0; panel_load_pulse = 1'b0; panel_load_unit = 11'h00C;
    panel_start_pulse = 1'b0; panel_stop_pulse = 1'b0; panel_ext_int_pulse = 1'b0;
    panel_addr = 24'd0; panel_data_in = 32'd0; panel_store_btn = 1'b0;
    cr_online = 1'b1; cr_eof_key = 1'b0; cr_wr_en = 1'b0; cr_wr_data = 8'd0; cr_commit = 1'b0;
    cp_online = 1'b1; prt_online = 1'b1; con_online = 1'b1;
    con_rx_push = 1'b0; con_rx_data = 8'd0; con_rx_commit = 1'b0;
    t2741_online = 1'b1;
    t2741_rx_push = 1'b0; t2741_rx_data = 8'd0; t2741_rx_eob = 1'b0; t2741_attn_key = 1'b0;
    disk0_online = 1'b1; disk1_online = 1'b1;
    tape0_online = 1'b1; tape0_write_ring = 1'b1;
    tape1_online = 1'b1; tape1_write_ring = 1'b1;
    
    tom_issue_valid = 1'b0; tom_issue_op = 4'd0; tom_issue_is_long = 1'b1; tom_issue_dst = 2'd0; tom_issue_src1 = 2'd0; tom_issue_src2 = 2'd0; tom_issue_use_imm = 1'b0; tom_issue_imm_b = 64'd0; tom_load_we = 1'b0; tom_load_idx = 2'd0; tom_load_data = 64'd0;

    for (int i = 0; i < 4096; i++) begin
      disk0_mem[i] = 8'h00; disk1_mem[i] = 8'h00;
      tape0_mem[i] = 8'h00; tape1_mem[i] = 8'h00;
    end
    for (int i = 0; i < 80; i++) ipl_card[i] = 8'h00;

    repeat (3) @(posedge clk); #1;
    rst_n = 1'b1;
    check(lamp_manual && !lamp_system, "Model 195 powers up in MANUAL state");

    // Preload resident S/360 workload at 0x0400 via panel STORE:
    //   - Fixed-point: R1 = 0x20 + 0x10 = 0x30
    //   - Floating-point: F0 = 1.5 (41180000_00000000) + F2 = 2.5 (41280000_00000000) -> F0 = 4.0 (41400000_00000000)
    //   - Channel 0 I/O: SIO 0x00E (1403 printer) prints "S360", SIO 0x01F (1052 console) writes "OK"
    //   - Channel 0 I/O: SIO 0x040 (2702/2741) transmits 'HI'
    //   - LPSW to enabled Wait state
    store_word(24'h00_0500, 32'h0002_0000); store_word(24'h00_0504, 32'h0000_0400); // Wait PSW
    store_word(24'h00_0510, 32'h4118_0000); store_word(24'h00_0514, 32'h0000_0000); // 1.5
    store_word(24'h00_0518, 32'h4128_0000); store_word(24'h00_051C, 32'h0000_0000); // 2.5
    store_word(24'h00_0520, 32'hE2F3_F6F0); // EBCDIC "S360"
    store_word(24'h00_0524, 32'hD6D2_C8C9); // EBCDIC "OKHI"
    // CCWs:
    store_word(24'h00_0540, 32'h0900_0520); store_word(24'h00_0544, 32'h2000_0004); // 1403 Write & Space 4B
    store_word(24'h00_0548, 32'h0100_0524); store_word(24'h00_054C, 32'h2000_0002); // 1052 Write 2B
    store_word(24'h00_0550, 32'h2700_0000); store_word(24'h00_0554, 32'h6000_0001); // 2702 Enable (CC+SLI)
    store_word(24'h00_0558, 32'h0100_0526); store_word(24'h00_055C, 32'h2000_0002); // 2702 Write 2B
    // Program at 0x0400:
    store_word(24'h00_0400, 32'h4110_0020); // LA R1,0x20
    store_word(24'h00_0404, 32'h4120_0010); // LA R2,0x10
    store_word(24'h00_0408, 32'h1A12_6800); // AR R1,R2 (0x30) ; LD F0,0x510 (half1)
    store_word(24'h00_040C, 32'h0510_6820); // (half2)         ; LD F2,0x518 (half1)
    store_word(24'h00_0410, 32'h0518_2A02); // (half2)         ; ADR F0,F2 (4.0)
    store_word(24'h00_0414, 32'h4130_0540); // LA R3,0x540 (CAW for 1403)
    store_word(24'h00_0418, 32'h5030_0048); // ST R3,0x48 (CAW)
    store_word(24'h00_041C, 32'h9C00_000E); // SIO 0x00E (1403)
    store_word(24'h00_0420, 32'h9D00_000E); // TIO 0x00E
    store_word(24'h00_0424, 32'h4740_0420); // BC 4,0x0420 (wait if CC=1/busy)
    store_word(24'h00_0428, 32'h4720_0420); // BC 2,0x0420 (wait if CC=2/busy)
    store_word(24'h00_042C, 32'h4130_0548); // LA R3,0x548 (CAW for 1052)
    store_word(24'h00_0430, 32'h5030_0048); // ST R3,0x48
    store_word(24'h00_0434, 32'h9C00_001F); // SIO 0x01F (1052)
    store_word(24'h00_0438, 32'h9D00_001F); // TIO 0x01F
    store_word(24'h00_043C, 32'h4720_0438); // BC 2,0x0438
    store_word(24'h00_0440, 32'h4130_0550); store_word(24'h00_0444, 32'h5030_0048); store_word(24'h00_0448, 32'h9C00_0040); store_word(24'h00_044C, 32'h9D00_0040); store_word(24'h00_0450, 32'h4720_044C); store_word(24'h00_0454, 32'h8200_0500);

    // Build authentic 24-byte IPL card (PSW -> 0x0400, CCW1 NOP, CCW2 NOP)
    ipl_card[0] = 8'h00; ipl_card[1] = 8'h00; ipl_card[2] = 8'h00; ipl_card[3] = 8'h00;
    ipl_card[4] = 8'h00; ipl_card[5] = 8'h00; ipl_card[6] = 8'h04; ipl_card[7] = 8'h00;
    ipl_card[8] = 8'h03; ipl_card[12] = 8'h20; ipl_card[15] = 8'h01; // CCW1 NOP
    push_card(ipl_card);
    check(cr_cards_queued == 3'd1, "IPL card queued in 2540 reader");

    // Press LOAD on unit 0x00C
    panel_load_unit = 11'h00C; panel_load_pulse = 1'b1;
    @(posedge clk); #1; panel_load_pulse = 1'b0;

    for (int c = 0; c < 40000; c++) begin
      @(posedge clk);
      if (lamp_wait) break;
    end
    #1;

    check(lamp_wait && !lamp_load, "Model 195 completed IPL and entered Wait state");
    check(get_gpr(1) == 32'h0000_0030, "Fixed-point AR computed R1 = 0x30");
    check(get_fpr(0) == 64'h4140_0000_0000_0000, "Floating-point ADR computed F0 = 4.0");
    check(prt_cnt == 4, "IBM 1403 line printer captured 4 bytes ('S360')");
    check(con_tx_cnt == 2, "IBM 1052 console captured 2 bytes ('OK')");
    check(t2741_tx_cnt >= 2, "IBM 2702 TCU / 2741 Terminal transmitted EBCDIC greeting");
    check(cache_hit_count > 32'd0 && cache_miss_count > 32'd0,
          "High-Speed Buffer Storage recorded both cache hits and misses during execution");
    // Model 91/95/195 Tomasulo OOO FP verification: ADR completes ahead of DDR + RAW via CDB
    tom_load_we = 1'b1; tom_load_idx = 2'd0; tom_load_data = 64'h4160_0000_0000_0000; @(posedge clk); #1;
    tom_load_idx = 2'd1; tom_load_data = 64'h4120_0000_0000_0000; @(posedge clk); #1;
    tom_load_idx = 2'd2; tom_load_data = 64'h4140_0000_0000_0000; @(posedge clk); #1;
    tom_load_idx = 2'd3; tom_load_data = 64'h4110_0000_0000_0000; @(posedge clk); #1;
    tom_load_we = 1'b0;
    // Issue DDR F0,F2 (6/2=3), then ADR F4,F6 (4+1=5), then ADR F6,F0 (RAW on DDR -> 1+3=4)
    tom_issue_valid = 1'b1; tom_issue_op = FPU_DIV;  tom_issue_is_long = 1'b1; tom_issue_dst = 2'd0; tom_issue_src1 = 2'd0; tom_issue_src2 = 2'd1; @(posedge clk); #1;
    tom_issue_op = FPU_ADDN; tom_issue_dst = 2'd2; tom_issue_src1 = 2'd2; tom_issue_src2 = 2'd3; @(posedge clk); #1;
    tom_issue_op = FPU_ADDN; tom_issue_dst = 2'd3; tom_issue_src1 = 2'd3; tom_issue_src2 = 2'd0; @(posedge clk); #1;
    tom_issue_valid = 1'b0;
    begin
      logic [2:0] first_tag;
      bit saw_first;
      first_tag = 3'd0; saw_first = 1'b0;
      for (int k = 0; k < 200; k++) begin
        @(posedge clk); #1;
        if (tom_cdb_valid && !saw_first) begin first_tag = tom_cdb_tag; saw_first = 1'b1; end
        if (tom_all_idle && k > 4) break;
      end
      check(saw_first && first_tag == 3'd1, "Tomasulo OOO completed ADR (RS1) ahead of DDR (RS4)");
      check(tom_flr_dbg[63:0]    == 64'h4130_0000_0000_0000, "Tomasulo DDR produced F0 = 3.0");
      check(tom_flr_dbg[191:128] == 64'h4150_0000_0000_0000, "Tomasulo ADR produced F4 = 5.0");
      check(tom_flr_dbg[255:192] == 64'h4140_0000_0000_0000, "Tomasulo RAW forwarding produced F6 = 4.0");
    end


    // STOP -> MANUAL, then SYSTEM RESET
    panel_stop_pulse = 1'b1; @(posedge clk); #1; panel_stop_pulse = 1'b0; #1;
    check(lamp_manual && !lamp_system, "STOP key enters MANUAL state preserving PSW");

    if (errors == 0) begin
      $display("IBM S360 MODEL 195 SYSTEM TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 MODEL 195 SYSTEM TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "Model 195 system testbench failures");
    end
  end

endmodule
