// Integrated S/360 CPU + Channel + Peripheral Suite Testbench (M14).
//
// Instantiates ibm_s360_cpu connected through ibm_s360_dev_mux to all four
// synthesizable peripheral controllers:
//   - 0x00C: IBM 2540 Card Reader
//   - 0x00E: IBM 1403 Line Printer
//   - 0x01F: IBM 1052 Operator Console
//   - 0x190: IBM 2311 Disk Storage Drive / 2841 Control Unit (CKD)
//
// Tests:
//   1. 1052 console: Write+CR (0x09), Alarm (0x0B), Read Inquiry (0x0A),
//      invalid command -> UC + Sense (0x04, sense=0x80).
//   2. 2540 card reader: 80-byte card read (0x02) + EOF Unit Exception (US_UE).
//   3. 1403 line printer: Write & Space 2 (0x11) chained to Skip Ch 1 (0x8B).
//   4. 2311 DASD: Seek (0x07) + Search ID Equal (0x31) + TIC loop + Read Data
//      (0x06), Write Data (0x05), and Set File Mask (0x1F) write-inhibit +
//      6-byte Sense (0x04, sense[0]=0x02).
//   5. End-to-end Standalone Disk IPL from 2311 (0x190): boots a S/360 program
//      from Cyl 0 Head 0 R1/R2 that prints "IPL!" on the 1403 printer (0x00E).
`timescale 1ns/1ps

module tb_ibm_s360_periph;

  `include "ibm_s360_defs.svh"

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic cpu_rst_n = 1'b0;
  always #5 clk = ~clk;

  // 32 KiB main storage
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
        if (mem_wbe[i]) mem[mem_addr[14:2]][8*i +: 8] <= mem_wdata[8*i +: 8];
      end
    end
  end

  // CPU <-> Channel Device Mux signals
  logic        ipl_req = 1'b0;
  logic [10:0] ipl_dev_addr = 11'h190;
  logic        ipl_active;
  logic [6:0]  io_chan_present;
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

  logic ipl_failed_tb, stopped_tb, io_ch_busy_tb;

  ibm_s360_cpu #(.RESET_IA(24'h00_0100)) u_cpu (
      .clk             (clk),
      .rst_n           (cpu_rst_n),
      .ext_timer_req   (1'b0),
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
      .key_we          (1'b0),
      .key_block       (6'd0),
      .key_data        (4'd0),
      .key_fetch_protect(1'b0),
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

  // Device mux arrays: 0=2540(00C), 1=1403(00E), 2=1052(01F), 3=2311(190), 4=2400(180), 5=2702(040)
  localparam int N_DEVS = 6;
  logic [N_DEVS-1:0]    dev_ready;
  logic [N_DEVS-1:0]    dev_cmd_valid;
  logic [7:0]           dev_cmd_code;
  logic [N_DEVS-1:0]    dev_wr_valid;
  logic [7:0]           dev_wr_data;
  logic [N_DEVS-1:0]    dev_wr_ready;
  logic [N_DEVS-1:0]    dev_rd_req;
  logic [N_DEVS-1:0]    dev_rd_valid;
  logic [N_DEVS*8-1:0]  dev_rd_data;
  logic [N_DEVS-1:0]    dev_rd_eof;
  logic [N_DEVS-1:0]    dev_done;
  logic [N_DEVS*8-1:0]  dev_status;
  logic [N_DEVS-1:0]    dev_halt_req;

  ibm_s360_dev_mux #(.N_DEVS(N_DEVS)) u_mux (
      .clk            (clk),
      .rst_n          (rst_n),
      .io_chan_present(io_chan_present),
      .io_dev_present (io_dev_present),
      .io_dev_ready   (io_dev_ready),
      .io_dev_addr    (io_dev_addr),
      .io_cmd_valid   (io_cmd_valid),
      .io_cmd_code    (io_cmd_code),
      .io_wr_valid    (io_wr_valid),
      .io_wr_data     (io_wr_data),
      .io_wr_ready    (io_wr_ready),
      .io_rd_req      (io_rd_req),
      .io_rd_valid    (io_rd_valid),
      .io_rd_data     (io_rd_data),
      .io_rd_eof      (io_rd_eof),
      .io_dev_done    (io_dev_done),
      .io_dev_status  (io_dev_status),
      .io_halt_req    (io_halt_req),
      .dev_en         (6'b111111),
      .dev_addr_cfg   ({11'h040, 11'h180, 11'h190, 11'h01F, 11'h00E, 11'h00C}),
      .dev_ready      (dev_ready),
      .dev_cmd_valid  (dev_cmd_valid),
      .dev_cmd_code   (dev_cmd_code),
      .dev_wr_valid   (dev_wr_valid),
      .dev_wr_data    (dev_wr_data),
      .dev_wr_ready   (dev_wr_ready),
      .dev_rd_req     (dev_rd_req),
      .dev_rd_valid   (dev_rd_valid),
      .dev_rd_data    (dev_rd_data),
      .dev_rd_eof     (dev_rd_eof),
      .dev_done       (dev_done),
      .dev_status     (dev_status),
      .dev_halt_req   (dev_halt_req)
  );

  // Device 0: IBM 2540 Card Reader (0x00C)
  logic       cr_eof_key = 1'b0;
  logic       cr_wr_en   = 1'b0;
  logic [7:0] cr_wr_data = 8'd0;
  logic       cr_commit  = 1'b0;
  logic [2:0] cr_cards;
  logic       cr_punch_valid, cr_punch_done;
  logic [7:0] cr_punch_data;

  ibm_s360_2540 #(.IS_PUNCH(1'b0), .CARD_LEN(80)) u_2540 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[0]),
      .dev_cmd_valid(dev_cmd_valid[0]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[0]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[0]),
      .dev_rd_req   (dev_rd_req[0]),
      .dev_rd_valid (dev_rd_valid[0]),
      .dev_rd_data  (dev_rd_data[7:0]),
      .dev_rd_eof   (dev_rd_eof[0]),
      .dev_done     (dev_done[0]),
      .dev_status   (dev_status[7:0]),
      .dev_halt_req (dev_halt_req[0]),
      .online       (1'b1),
      .eof_key      (cr_eof_key),
      .card_wr_en   (cr_wr_en),
      .card_wr_data (cr_wr_data),
      .card_commit  (cr_commit),
      .cards_queued (cr_cards),
      .punch_valid  (cr_punch_valid),
      .punch_data   (cr_punch_data),
      .punch_done   (cr_punch_done)
  );

  // Device 1: IBM 1403 Line Printer (0x00E)
  logic       prt_valid, prt_eol, prt_ff;
  logic [7:0] prt_data;
  logic [1:0] prt_space;

  ibm_s360_1403 u_1403 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[1]),
      .dev_cmd_valid(dev_cmd_valid[1]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[1]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[1]),
      .dev_rd_req   (dev_rd_req[1]),
      .dev_rd_valid (dev_rd_valid[1]),
      .dev_rd_data  (dev_rd_data[15:8]),
      .dev_rd_eof   (dev_rd_eof[1]),
      .dev_done     (dev_done[1]),
      .dev_status   (dev_status[15:8]),
      .dev_halt_req (dev_halt_req[1]),
      .online       (1'b1),
      .prt_valid    (prt_valid),
      .prt_data     (prt_data),
      .prt_eol      (prt_eol),
      .prt_space    (prt_space),
      .prt_ff       (prt_ff)
  );

  // Device 2: IBM 1052 Operator Console (0x01F)
  logic       con_tx_valid, con_tx_cr, con_alarm, con_proceed;
  logic [7:0] con_tx_data;
  logic       con_rx_push = 1'b0;
  logic [7:0] con_rx_data = 8'd0;
  logic       con_rx_commit = 1'b0;

  ibm_s360_1052 u_1052 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[2]),
      .dev_cmd_valid(dev_cmd_valid[2]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[2]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[2]),
      .dev_rd_req   (dev_rd_req[2]),
      .dev_rd_valid (dev_rd_valid[2]),
      .dev_rd_data  (dev_rd_data[23:16]),
      .dev_rd_eof   (dev_rd_eof[2]),
      .dev_done     (dev_done[2]),
      .dev_status   (dev_status[23:16]),
      .dev_halt_req (dev_halt_req[2]),
      .online       (1'b1),
      .tx_valid     (con_tx_valid),
      .tx_data      (con_tx_data),
      .tx_cr        (con_tx_cr),
      .alarm_pulse  (con_alarm),
      .proceed_lamp (con_proceed),
      .rx_push      (con_rx_push),
      .rx_data      (con_rx_data),
      .rx_commit    (con_rx_commit)
  );

  // Device 3: IBM 2311 Disk Storage Drive (0x190, 4 cyls x 2 heads x 1024 B = 8 KiB)
  logic [7:0]  disk_img [0:8191];
  logic [19:0] disk_addr;
  logic        disk_we;
  logic [7:0]  disk_wdata;
  logic [7:0]  disk_rdata;

  assign disk_rdata = disk_img[disk_addr[12:0]];
  always @(posedge clk) begin
    if (disk_we) disk_img[disk_addr[12:0]] <= disk_wdata;
  end

  ibm_s360_2311 #(.NUM_CYLS(4), .NUM_HEADS(2), .TRACK_BYTES(1024)) u_2311 (
      .clk          (clk),
      .rst_n        (rst_n),
      .ch_busy      (io_ch_busy_tb),
      .dev_ready    (dev_ready[3]),
      .dev_cmd_valid(dev_cmd_valid[3]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[3]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[3]),
      .dev_rd_req   (dev_rd_req[3]),
      .dev_rd_valid (dev_rd_valid[3]),
      .dev_rd_data  (dev_rd_data[31:24]),
      .dev_rd_eof   (dev_rd_eof[3]),
      .dev_done     (dev_done[3]),
      .dev_status   (dev_status[31:24]),
      .dev_halt_req (dev_halt_req[3]),
      .online       (1'b1),
      .disk_addr    (disk_addr),
      .disk_we      (disk_we),
      .disk_wdata   (disk_wdata),
      .disk_rdata   (disk_rdata)
  );

  // Device 4: IBM 2400 Magnetic Tape Unit / 2803 CU (0x180)
  logic        tape_write_ring = 1'b1;
  logic        tape_at_load_pt;
  logic        tape_unload_pulse;
  logic [19:0] tape_cur_pos;
  logic [19:0] tape_addr;
  logic        tape_we;
  logic [7:0]  tape_wdata;
  logic [7:0]  tape_rdata;
  logic [7:0]  tape_img [0:4095];

  assign tape_rdata = tape_img[tape_addr[11:0]];
  always @(posedge clk) begin
    if (tape_we) tape_img[tape_addr[11:0]] <= tape_wdata;
  end

  ibm_s360_2400 #(.TAPE_BYTES(4096)) u_2400 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[4]),
      .dev_cmd_valid(dev_cmd_valid[4]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[4]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[4]),
      .dev_rd_req   (dev_rd_req[4]),
      .dev_rd_valid (dev_rd_valid[4]),
      .dev_rd_data  (dev_rd_data[39:32]),
      .dev_rd_eof   (dev_rd_eof[4]),
      .dev_done     (dev_done[4]),
      .dev_status   (dev_status[39:32]),
      .dev_halt_req (dev_halt_req[4]),
      .online       (1'b1),
      .write_ring   (tape_write_ring),
      .at_load_pt   (tape_at_load_pt),
      .unload_pulse (tape_unload_pulse),
      .cur_pos      (tape_cur_pos),
      .tape_addr    (tape_addr),
      .tape_we      (tape_we),
      .tape_wdata   (tape_wdata),
      .tape_rdata   (tape_rdata)
  );

  // Device 5: IBM 2702 Transmission Control Unit / 2741 Terminal (0x040)
  logic       t2741_online  = 1'b1;
  logic       t2741_enabled;
  logic       t2741_kbd_unlk;
  logic       t2741_tx_valid;
  logic [7:0] t2741_tx_data;
  logic       t2741_tx_eob;
  logic       t2741_tx_break;
  logic       t2741_rx_push = 1'b0;
  logic [7:0] t2741_rx_data = 8'd0;
  logic       t2741_rx_eob  = 1'b0;
  logic       t2741_attn    = 1'b0;

  ibm_s360_2702 u_2702 (
      .clk          (clk),
      .rst_n        (rst_n),
      .dev_ready    (dev_ready[5]),
      .dev_cmd_valid(dev_cmd_valid[5]),
      .dev_cmd_code (dev_cmd_code),
      .dev_wr_valid (dev_wr_valid[5]),
      .dev_wr_data  (dev_wr_data),
      .dev_wr_ready (dev_wr_ready[5]),
      .dev_rd_req   (dev_rd_req[5]),
      .dev_rd_valid (dev_rd_valid[5]),
      .dev_rd_data  (dev_rd_data[47:40]),
      .dev_rd_eof   (dev_rd_eof[5]),
      .dev_done     (dev_done[5]),
      .dev_status   (dev_status[47:40]),
      .dev_halt_req (dev_halt_req[5]),
      .online       (t2741_online),
      .line_enabled (t2741_enabled),
      .kbd_unlocked (t2741_kbd_unlk),
      .tx_valid     (t2741_tx_valid),
      .tx_data      (t2741_tx_data),
      .tx_eob       (t2741_tx_eob),
      .tx_break     (t2741_tx_break),
      .rx_push      (t2741_rx_push),
      .rx_data      (t2741_rx_data),
      .rx_eob       (t2741_rx_eob),
      .attn_key     (t2741_attn)
  );

  // Capture monitors for 1052 console, 1403 printer, and 2741 terminal
  logic [7:0] con_cap [0:31];
  int         con_cap_len = 0;
  bit         con_cr_seen = 1'b0;
  bit         con_alarm_seen = 1'b0;

  logic [7:0] prt_cap [0:31];
  int         prt_cap_len = 0;
  int         prt_eol_cnt = 0;
  logic [1:0] prt_last_space = 2'd0;
  bit         prt_ff_seen = 1'b0;

  logic [7:0] t2741_cap [0:31];
  int         t2741_cap_len = 0;
  bit         t2741_eob_seen = 1'b0;
  bit         t2741_brk_seen = 1'b0;

  always @(posedge clk) begin
    if (rst_n) begin
      if (con_tx_valid) begin
        con_cap[con_cap_len[4:0]] <= con_tx_data;
        con_cap_len <= con_cap_len + 1;
      end
      if (con_tx_cr) con_cr_seen <= 1'b1;
      if (con_alarm) con_alarm_seen <= 1'b1;
      if (t2741_tx_valid) begin
        t2741_cap[t2741_cap_len[4:0]] <= t2741_tx_data;
        t2741_cap_len <= t2741_cap_len + 1;
      end
      if (t2741_tx_eob)   t2741_eob_seen <= 1'b1;
      if (t2741_tx_break) t2741_brk_seen <= 1'b1;
      if (prt_valid) begin
        prt_cap[prt_cap_len[4:0]] <= prt_data;
        prt_cap_len <= prt_cap_len + 1;
      end
      if (prt_eol) begin
        prt_eol_cnt <= prt_eol_cnt + 1;
        if (prt_ff) prt_ff_seen <= 1'b1;
        else        prt_last_space <= prt_space;
      end
    end
  end

  // Helpers
  int checks = 0;
  int errors = 0;

  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic check_word(input logic [23:0] a, input logic [31:0] exp, input string msg);
    checks++;
    if (mem[a[14:2]] !== exp) begin
      $display("FAIL: mem[%06h] = %08h, expected %08h (%0s)", a, mem[a[14:2]], exp, msg);
      errors++;
    end
  endtask

  task automatic poke_word(input logic [23:0] a, input logic [31:0] d);
    mem[a[14:2]] = d;
  endtask

  task automatic poke_dw(input logic [23:0] a, input logic [63:0] d);
    poke_word(a, d[63:32]);
    poke_word(a + 24'd4, d[31:0]);
  endtask

  function automatic logic [3:0] hex_nibble(input byte c);
    if (c >= "0" && c <= "9")      hex_nibble = c[3:0] - 4'h0;
    else if (c >= "A" && c <= "F") hex_nibble = c[3:0] + 4'h9;
    else if (c >= "a" && c <= "f") hex_nibble = c[3:0] + 4'h9;
    else                           hex_nibble = 4'd0;
  endfunction

  task automatic poke_hex(input logic [23:0] base, input string s);
    int n;
    n = s.len() / 2;
    for (int i = 0; i < n; i++) begin
      logic [7:0] b;
      logic [23:0] a;
      b = {hex_nibble(s.getc(2*i)), hex_nibble(s.getc(2*i + 1))};
      a = base + i[23:0];
      mem[a[14:2]][(3 - int'(a[1:0])) * 8 +: 8] = b;
    end
  endtask

  task automatic clear_all();
    for (int i = 0; i < MEM_WORDS; i++) mem[i] = 32'd0;
    for (int i = 0; i < 8192; i++) disk_img[i] = 8'hFF;
    for (int i = 0; i < 4096; i++) tape_img[i] = 8'h00;
    tape_write_ring = 1'b1;
    con_cap_len = 0; con_cr_seen = 1'b0; con_alarm_seen = 1'b0;
    prt_cap_len = 0; prt_eol_cnt = 0; prt_last_space = 2'd0; prt_ff_seen = 1'b0;
    cr_eof_key = 1'b0; cr_wr_en = 1'b0; cr_commit = 1'b0;
    con_rx_push = 1'b0; con_rx_commit = 1'b0;
    ipl_req = 1'b0;
    rst_n = 1'b0;
    cpu_rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
  endtask

  // Write a CKD record into disk_img at (cyl, head, off) and return next offset
  task automatic write_ckd_rec(
      input int cyl, input int head, input int off,
      input int r_num, input int dlen,
      input logic [31:0] w0, input logic [31:0] w1, input logic [31:0] w2,
      input logic [31:0] w3, input logic [31:0] w4, input logic [31:0] w5
  );
    int base;
    logic [7:0] bytes [0:23];
    base = (cyl * 2 + head) * 1024 + off;
    disk_img[base + 0] = cyl[15:8];
    disk_img[base + 1] = cyl[7:0];
    disk_img[base + 2] = head[15:8];
    disk_img[base + 3] = head[7:0];
    disk_img[base + 4] = r_num[7:0];
    disk_img[base + 5] = 8'd0; // KL=0
    disk_img[base + 6] = dlen[15:8];
    disk_img[base + 7] = dlen[7:0];
    {bytes[0], bytes[1], bytes[2], bytes[3]}     = w0;
    {bytes[4], bytes[5], bytes[6], bytes[7]}     = w1;
    {bytes[8], bytes[9], bytes[10], bytes[11]}   = w2;
    {bytes[12], bytes[13], bytes[14], bytes[15]} = w3;
    {bytes[16], bytes[17], bytes[18], bytes[19]} = w4;
    {bytes[20], bytes[21], bytes[22], bytes[23]} = w5;
    for (int i = 0; i < dlen && i < 24; i++) begin
      disk_img[base + 8 + i] = bytes[i];
    end
  endtask

  initial begin
    // =========================================================================
    // Test 1: IBM 1052 Operator Console (0x01F) -- Write+CR, Alarm, Read
    // Inquiry, invalid command -> UC + Sense (0x80).
    // =========================================================================
    clear_all();
    // Preload operator keyboard line "OK" (EBCDIC D6 D2)
    @(posedge clk);
    con_rx_push = 1'b1; con_rx_data = 8'hD6; @(posedge clk);
    con_rx_push = 1'b1; con_rx_data = 8'hD2; @(posedge clk);
    con_rx_push = 1'b0; con_rx_commit = 1'b1; @(posedge clk);
    con_rx_commit = 1'b0;

    poke_word(24'h00_0240, 32'hC8C9_5A00); // "HI!"
    poke_word(24'h00_0048, 32'h0000_0200);
    // CCW0 (0x200): Write+CR 3 bytes from 0x240, CC=1
    poke_dw(24'h00_0200, 64'h0900_0240_4000_0003);
    // CCW1 (0x208): Audible Alarm (0x0B), CC|SLI
    poke_dw(24'h00_0208, 64'h0B00_0000_6000_0001);
    // CCW2 (0x210): Read Inquiry (0x0A) 2 bytes -> 0x250, flags=0
    poke_dw(24'h00_0210, 64'h0A00_0250_0000_0002);
    // CCW3 (0x220): Invalid cmd 0x1D -> UC (sense=0x80)
    poke_dw(24'h00_0220, 64'h1D00_0240_0000_0001);
    // CCW4 (0x228): Sense (0x04) 1 byte -> 0x254
    poke_dw(24'h00_0228, 64'h0400_0254_0000_0001);

    // SIO 01F; poll TIO; update CAW->0x220; SIO 01F; poll TIO; CAW->0x228; SIO 01F; poll TIO; loop
    poke_word(24'h00_0260, 32'h0000_0220);
    poke_word(24'h00_0264, 32'h0000_0228);
    poke_hex(24'h00_0100, "9C00001F9D00001F4720010458100260501000489C00001F9D00001F4720011858100264501000489C00001F9D00001F4720012C41F0013807FF");
    cpu_rst_n = 1'b1;
    repeat (800) @(posedge clk);

    check(con_cap_len == 3, "1052 did not capture 3 TX bytes");
    check({con_cap[0], con_cap[1], con_cap[2]} === 24'hC8C95A, "1052 TX data mismatch");
    check(con_cr_seen, "1052 Write+CR did not pulse tx_cr");
    check(con_alarm_seen, "1052 Alarm (0x0B) did not pulse alarm_pulse");
    check_word(24'h00_0250, 32'hD6D2_0000, "1052 Read Inquiry DMA bytes");
    check_word(24'h00_0254, 32'h8000_0000, "1052 Sense byte 0x80 (Command Reject)");

    // =========================================================================
    // Test 2: IBM 2540 Card Reader (0x00C) -- 80-byte card read + EOF (US_UE).
    // =========================================================================
    clear_all();
    for (int i = 0; i < 80; i++) begin
      cr_wr_en = 1'b1; cr_wr_data = i[7:0] + 8'h10; @(posedge clk);
    end
    cr_wr_en = 1'b0; cr_commit = 1'b1; cr_eof_key = 1'b1; @(posedge clk);
    cr_commit = 1'b0;

    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0200_0300_0000_0050); // READ 80 bytes -> 0x300
    // SIO 00C; poll TIO; SIO 00C (EOF!); poll TIO; loop
    poke_hex(24'h00_0100, "9C00000C9D00000C472001049C00000C9D00000C4720011041F0011C07FF");
    cpu_rst_n = 1'b1;
    repeat (600) @(posedge clk);

    check_word(24'h00_0300, 32'h1011_1213, "2540 card first 4 bytes");
    check_word(24'h00_034C, 32'h5C5D_5E5F, "2540 card last 4 bytes");
    check_word(24'h00_0044, 32'h0D40_0050, "2540 second read EOF CSW (CE|DE|UE|IL, res=80)");

    // =========================================================================
    // Test 3: IBM 1403 Line Printer (0x00E) -- Write+Space 2 chained to Skip Ch 1.
    // =========================================================================
    clear_all();
    poke_word(24'h00_0240, 32'hE2F3_F6F0); // "S360"
    poke_word(24'h00_0244, 32'h40D6_D25A); // " OK!"
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h1100_0240_4000_0008); // Write & Space 2, CC=1
    poke_dw(24'h00_0208, 64'h8B00_0000_2000_0001); // Skip to Channel 1, SLI=1
    poke_hex(24'h00_0100, "9C00000E9D00000E4720010441F0011007FF");
    cpu_rst_n = 1'b1;
    repeat (400) @(posedge clk);

    check(prt_cap_len == 8, "1403 did not print 8 bytes");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hE2F3_F6F0, "1403 bytes 0..3");
    check({prt_cap[4], prt_cap[5], prt_cap[6], prt_cap[7]} === 32'h40D6_D25A, "1403 bytes 4..7");
    check(prt_eol_cnt == 2, "1403 did not emit 2 carriage-control pulses");
    check(prt_last_space == 2'd2, "1403 did not decode Space 2");
    check(prt_ff_seen, "1403 did not decode Skip to Channel 1 (form feed)");

    // =========================================================================
    // Test 4: IBM 2311 DASD (0x190) -- Seek + Search ID Equal + TIC loop +
    // Read Data, Write Data, and Set File Mask write-inhibit + 6-byte Sense.
    // =========================================================================
    clear_all();
    // Populate Cyl 1, Head 1 with R1 (8 bytes) and R2 (8 bytes)
    write_ckd_rec(1, 1, 0,  1, 8, 32'hAAAA_BBBB, 32'hCCCC_DDDD, 0, 0, 0, 0);
    write_ckd_rec(1, 1, 16, 2, 8, 32'h1234_5678, 32'h9ABC_DEF0, 0, 0, 0, 0);

    // Seek arg (6 bytes at 0x240): BB=0000, CC=0001, HH=0001
    poke_word(24'h00_0240, 32'h0000_0001);
    poke_word(24'h00_0244, 32'h0001_0000);
    // Search ID arg (5 bytes at 0x248): CC=0001, HH=0001, R=02
    poke_word(24'h00_0248, 32'h0001_0001);
    poke_word(24'h00_024C, 32'h0200_0000);
    // Write payload (8 bytes at 0x250) + File Mask write-inhibit 0x40 (2841 p. 14) at 0x258
    poke_word(24'h00_0250, 32'hCAFE_BABE);
    poke_word(24'h00_0254, 32'hFEED_FACE);
    poke_word(24'h00_0258, 32'h4000_0000);

    // Channel program 1 (0x200): Seek -> Search ID R2 -> TIC 0x208 -> Read Data -> 0x260
    poke_dw(24'h00_0200, 64'h0700_0240_4000_0006); // Seek, CC=1
    poke_dw(24'h00_0208, 64'h3100_0248_4000_0005); // Search ID Eq, CC=1
    poke_dw(24'h00_0210, 64'h0800_0208_0000_0000); // TIC -> 0x208
    poke_dw(24'h00_0218, 64'h0600_0260_0000_0008); // Read Data 8B -> 0x260

    // Channel program 2 (0x220): Seek -> Search ID R2 -> TIC 0x228 -> Write Data from 0x250
    poke_dw(24'h00_0220, 64'h0700_0240_4000_0006);
    poke_dw(24'h00_0228, 64'h3100_0248_4000_0005);
    poke_dw(24'h00_0230, 64'h0800_0228_0000_0000);
    poke_dw(24'h00_0238, 64'h0500_0250_0000_0008); // Write Data 8B

    // Channel program 3 (0x280): Set File Mask (0x40) -> Write Data (inhibited -> UC!)
    poke_dw(24'h00_0280, 64'h1F00_0258_4000_0001);
    poke_dw(24'h00_0288, 64'h0500_0250_0000_0008);
    // Channel program 4 (0x290): Sense 6 bytes -> 0x2A0
    poke_dw(24'h00_0290, 64'h0400_02A0_0000_0006);

    poke_word(24'h00_0048, 32'h0000_0200);
    poke_word(24'h00_02B0, 32'h0000_0220);
    poke_word(24'h00_02B4, 32'h0000_0280);
    poke_word(24'h00_02B8, 32'h0000_0290);
    poke_hex(24'h00_0100, "9C0001909D00019047200104581002B0501000489C0001909D00019047200118581002B4501000489C0001909D0001904720012C581002B8501000489C0001909D0001904720014041F0014C07FF");
    cpu_rst_n = 1'b1;
    repeat (1400) @(posedge clk);

    check_word(24'h00_0260, 32'h1234_5678, "2311 Search ID + TIC + Read Data word 0");
    check_word(24'h00_0264, 32'h9ABC_DEF0, "2311 Search ID + TIC + Read Data word 1");
    check({disk_img[3*1024 + 24], disk_img[3*1024 + 25],
           disk_img[3*1024 + 26], disk_img[3*1024 + 27]} === 32'hCAFE_BABE,
          "2311 Write Data updated disk image word 0");
    check({disk_img[3*1024 + 28], disk_img[3*1024 + 29],
           disk_img[3*1024 + 30], disk_img[3*1024 + 31]} === 32'hFEED_FACE,
          "2311 Write Data updated disk image word 1");
    check_word(24'h00_02A0, 32'h8004_0000, "2311 6-byte Sense = 0x8004 (Command Reject + File Protected)");

    // =========================================================================
    // Test 5: End-to-End Standalone Disk IPL from 2311 (0x190) booting a real
    // S/360 program that prints "IPL!" on the 1403 Line Printer (0x00E).
    // =========================================================================
    clear_all();
    // Cyl 0, Head 0, R1 (24 bytes):
    //   0x00: IPL PSW (IA=0x0400)
    //   0x08: IPL CCW1: Read Data (0x06) 28 bytes -> 0x0400, SLI=1, CC=0
    //   0x10: unused
    write_ckd_rec(0, 0, 0, 1, 24,
        32'h0000_0000, 32'h0000_0400,
        32'h0600_0400, 32'h2000_0018,
        32'h0000_0000, 32'h0000_0000);
    // Cyl 0, Head 0, R2 (28 bytes) loaded at 0x0400..0x041B:
    //   0x400: 4110 0410  LA  1,0x410 (printer CCW addr)
    //   0x404: 5010 0048  ST  1,0x48  (CAW)
    //   0x408: 9C00 000E  SIO 0x00E   (print "IPL!")
    //   0x40C: 47F0 040C  BC  15,0x40C (self-loop)
    //   0x410: 0900 0418 2000 0004 (CCW: Write+Space1 4 bytes from 0x418)
    //   0x418: C9D7 D35A  "IPL!"
    write_ckd_rec(0, 0, 32, 2, 24,
        32'h4110_0410, 32'h5010_0048,
        32'h9C00_000E, 32'h47F0_040C,
        32'h0900_0418, 32'h2000_0004);
    // Append 4 more bytes ("IPL!" = C9 D7 D3 5A) and set R2 dlen=28
    disk_img[32 + 7]  = 8'd28;
    disk_img[32 + 32] = 8'hC9; // 'I'
    disk_img[32 + 33] = 8'hD7; // 'P'
    disk_img[32 + 34] = 8'hD3; // 'L'
    disk_img[32 + 35] = 8'h5A; // '!'
    // Update R1 CCW1 count to 28 (0x1C)
    disk_img[0 + 8 + 15] = 8'h1C;

    rst_n = 1'b0;
    cpu_rst_n = 1'b0;
    ipl_dev_addr = 11'h190;
    ipl_req = 1'b1;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    cpu_rst_n = 1'b1;
    repeat (2) @(posedge clk);
    ipl_req = 1'b0;
    repeat (800) @(posedge clk);

    check(!ipl_active, "Disk IPL did not complete");
    check_word(24'h00_0000, 32'h0000_0190, "Disk IPL stored device address 0x0190 at 0x02-0x03");
    check(prt_cap_len == 4, "Disk-IPL booted program did not print 4 bytes on 1403");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hC9D7_D35A,
          "Disk-IPL booted program did not print 'IPL!'");
    check(prt_eol_cnt == 1 && prt_last_space == 2'd1, "Disk-IPL 1403 Write+Space 1");

    // =========================================================================
    // Test 6: IBM 2400 Magnetic Tape (0x180) -- Write 2 records, WTM, Rewind,
    // Read Forward, FSB, Tape Mark (US_UE), BSB over TM, Read Backward (reverse
    // byte order), and File-Protect (!write_ring) -> UC + 6-byte Sense.
    // =========================================================================
    clear_all();
    poke_word(24'h00_0240, 32'hE3C1_D7C5); // "TAPE"
    poke_word(24'h00_0244, 32'hF15A_0000); // "1!"
    poke_word(24'h00_0248, 32'hD9C5_C3F2); // "REC2"

    // Program 1 (0x200): Write 6B -> Write 4B -> WTM -> Rewind -> Read 6B -> FSB -> Read (hits TM!)
    poke_dw(24'h00_0200, 64'h0100_0240_4000_0006); // Write 6B, CC=1
    poke_dw(24'h00_0208, 64'h0100_0248_4000_0004); // Write 4B, CC=1
    poke_dw(24'h00_0210, 64'h1F00_0000_6000_0001); // Write Tape Mark, CC|SLI
    poke_dw(24'h00_0218, 64'h0700_0000_6000_0001); // Rewind, CC|SLI
    poke_dw(24'h00_0220, 64'h0200_0260_4000_0006); // Read Forward 6B -> 0x260, CC=1
    poke_dw(24'h00_0228, 64'h3700_0000_6000_0001); // Forward Space Block, CC|SLI
    poke_dw(24'h00_0230, 64'h0200_0268_0000_0004); // Read Forward -> hits TM (US_UE)

    // Program 2 (0x280): Backspace Block over TM (returns CE|DE|UE)
    poke_dw(24'h00_0280, 64'h2700_0000_2000_0001);
    // Program 3 (0x288): Read Backward (0x0C) 4B of Record 2 -> high byte 0x273 (stores 'REC2' at 0x270..0x273)
    poke_dw(24'h00_0288, 64'h0C00_0273_0000_0004);

    poke_word(24'h00_0048, 32'h0000_0200);
    poke_word(24'h00_02B0, 32'h0000_0280);
    poke_word(24'h00_02B4, 32'h0000_0288);
    // SIO 180; poll TIO; save CSW status word (0x44) to 0x290; CAW->0x280; SIO; poll; CAW->0x288; SIO; poll; loop
    poke_hex(24'h00_0100, "9C0001809D000180472001045820004450200290581002B0501000489C0001809D00018047200120581002B4501000489C0001809D0001804720013447F00140");
    cpu_rst_n = 1'b1;
    repeat (1400) @(posedge clk);

    check_word(24'h00_0260, 32'hE3C1_D7C5, "2400 Read Forward record 1 bytes 0..3 ('TAPE')");
    check_word(24'h00_0264, 32'hF15A_0000, "2400 Read Forward record 1 bytes 4..5 ('1!')");
    check((mem[13'h00A4] & 32'hFF00_0000) === 32'h0D00_0000,
          "2400 Read Forward at Tape Mark returned CE|DE|UE (0x0D)");
    check_word(24'h00_0270, 32'hD9C5_C3F2, "2400 Read Backward descending DMA reconstructed 'REC2'");

    // Sub-test 6b: File-Protect (!write_ring) -> Write returns US_UC + 6-byte Sense
    cpu_rst_n = 1'b0;
    tape_write_ring = 1'b0;
    poke_dw(24'h00_0200, 64'h0100_0240_0000_0004); // Write -> UC (file protect)
    poke_dw(24'h00_0208, 64'h0400_02A0_0000_0006); // Sense 6 bytes -> 0x2A0
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_word(24'h00_02B0, 32'h0000_0208);
    poke_hex(24'h00_0100, "9C0001809D00018047200104581002B0501000489C0001809D0001804720011847F00124");
    repeat (2) @(posedge clk);
    cpu_rst_n = 1'b1;
    repeat (600) @(posedge clk);

    check((mem[13'h00A8] & 32'hFFFF_0000) === 32'h8042_0000,
          "2400 File-Protect Sense bytes 0..1 = 0x80 (Cmd Rej) / 0x42 (Ready|FileProtect)");

    // =========================================================================
    // Test 7: End-to-End Standalone Tape IPL from 2400 (0x180) booting an AWS
    // tape program that prints "TAPE" on the 1403 Line Printer (0x00E).
    // =========================================================================
    clear_all();
    // AWS Block 1 at pos=0 (24 bytes): IPL PSW (IA=0x0400) + IPL CCW1 (Read 0x02, 28B -> 0x400, SLI=1)
    tape_img[0] = 8'd24; tape_img[1] = 8'd0;
    tape_img[2] = 8'd0;  tape_img[3] = 8'd0;
    tape_img[4] = 8'hA0; tape_img[5] = 8'h00;
    // Payload bytes 6..29: PSW=00000000_00000400, CCW1=02000400_2000001C
    tape_img[6+6]  = 8'h04; tape_img[6+7]  = 8'h00;
    tape_img[6+8]  = 8'h02; tape_img[6+9]  = 8'h00; tape_img[6+10] = 8'h04; tape_img[6+11] = 8'h00;
    tape_img[6+12] = 8'h20; tape_img[6+13] = 8'h00; tape_img[6+14] = 8'h00; tape_img[6+15] = 8'h1C;

    // AWS Block 2 at pos=30 (28 bytes): S/360 boot program printing "TAPE" on 1403 (0x00E)
    tape_img[30] = 8'd28; tape_img[31] = 8'd0;
    tape_img[32] = 8'd24; tape_img[33] = 8'd0;
    tape_img[34] = 8'hA0; tape_img[35] = 8'h00;
    // 0x400: 4110 0410 (LA 1,0x410), 5010 0048 (ST 1,0x48), 9C00 000E (SIO 00E), 47F0 040C (loop)
    // 0x410: 0900 0418 2000 0004 (CCW: Write+Space1 4B from 0x418)
    // 0x418: E3C1 D7C5 ("TAPE")
    {tape_img[36], tape_img[37], tape_img[38], tape_img[39]} = 32'h4110_0410;
    {tape_img[40], tape_img[41], tape_img[42], tape_img[43]} = 32'h5010_0048;
    {tape_img[44], tape_img[45], tape_img[46], tape_img[47]} = 32'h9C00_000E;
    {tape_img[48], tape_img[49], tape_img[50], tape_img[51]} = 32'h47F0_040C;
    {tape_img[52], tape_img[53], tape_img[54], tape_img[55]} = 32'h0900_0418;
    {tape_img[56], tape_img[57], tape_img[58], tape_img[59]} = 32'h2000_0004;
    {tape_img[60], tape_img[61], tape_img[62], tape_img[63]} = 32'hE3C1_D7C5;

    rst_n = 1'b0;
    cpu_rst_n = 1'b0;
    ipl_dev_addr = 11'h180;
    ipl_req = 1'b1;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    cpu_rst_n = 1'b1;
    repeat (2) @(posedge clk);
    ipl_req = 1'b0;
    repeat (800) @(posedge clk);

    check(!ipl_active, "Tape IPL did not complete");
    check_word(24'h00_0000, 32'h0000_0180, "Tape IPL stored device address 0x0180 at 0x02-0x03");
    check(prt_cap_len == 4, "Tape-IPL booted program did not print 4 bytes on 1403");
    check({prt_cap[0], prt_cap[1], prt_cap[2], prt_cap[3]} === 32'hE3C1_D7C5,
          "Tape-IPL booted program did not print 'TAPE'");

    // =========================================================================
    // Test 7: IBM 2702 TCU / IBM 2741 Terminal (0x040, #409)
    //   Interactive TSO/CMS session:
    //   7a: Offline Sense -> returns 0x40 (Intervention Required)
    //   7b: Enable (0x27) -> Prepare (0x14) + ATTN key -> ATTN|CE|DE
    //   7c: Write (0x01) "LOGON:" + EOB -> Read (0x02) "CMS" -> Write Break (0x09) "OK" -> Disable (0x2F)
    // =========================================================================
    clear_all();
    t2741_cap_len = 0; t2741_eob_seen = 1'b0; t2741_brk_seen = 1'b0;
    t2741_online  = 1'b0;
    // 7a: Offline Sense (0x04) 1 byte -> 0x280
    poke_word(24'h00_0048, 32'h0000_0200);
    poke_dw(24'h00_0200, 64'h0400_0280_2000_0001); // Sense 1B, SLI
    poke_hex(24'h00_0100, "9C0000409D0000404720010441F0010C07FF");
    rst_n = 1'b0; cpu_rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1; cpu_rst_n = 1'b1;
    repeat (200) @(posedge clk);
    check(mem[13'h0A0][31:24] === 8'h40, "2702 offline Sense did not return 0x40 (Int Req)");

    // 7b + 7c: Full online interactive 2741 session
    clear_all();
    t2741_cap_len = 0; t2741_eob_seen = 1'b0; t2741_brk_seen = 1'b0;
    t2741_online  = 1'b1;
    // Chain 1 at 0x200: Enable (0x27) CC -> Prepare (0x14)
    poke_dw(24'h00_0200, 64'h2700_0000_6000_0001); // Enable, CC|SLI
    poke_dw(24'h00_0208, 64'h1400_0000_2000_0001); // Prepare, SLI
    // Chain 2 at 0x220: Write (0x01) "LOGON:" (6B from 0x260) CC -> Read (0x02) 8B -> 0x280 CC ->
    //                   Write Break (0x09) "OK" (2B from 0x268) CC -> Disable (0x2F)
    poke_dw(24'h00_0220, 64'h0100_0260_6000_0006); // Write 6B, CC|SLI
    poke_dw(24'h00_0228, 64'h0200_0280_6000_0008); // Read 8B, CC|SLI
    poke_dw(24'h00_0230, 64'h0900_0268_6000_0002); // Write Break 2B, CC|SLI
    poke_dw(24'h00_0238, 64'h2F00_0000_2000_0001); // Disable, SLI
    poke_hex(24'h00_0260, "D3D6C7D6D57A");          // "LOGON:" in EBCDIC
    poke_hex(24'h00_0268, "D6D2");                  // "OK" in EBCDIC
    // Program:
    //   0x100: LA 1,0x200; ST 1,0x48; SIO 0x040; TIO loop (0x10C);
    //   0x114: MVC 0x2A0(8),0x40 (save Prepare CSW);
    //   0x11A: LA 1,0x220; ST 1,0x48; SIO 0x040; TIO loop (0x126); self-loop (0x12E)
    poke_hex(24'h00_0100,
             "41100200501000489C0000409D0000404720010CD20702A0004041100220501000489C0000409D0000404720012641F0012E07FF");
    rst_n = 1'b0; cpu_rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1; cpu_rst_n = 1'b1;
    // Wait for Enable + Prepare to arm
    repeat (120) @(posedge clk);
    check(t2741_enabled, "2702 Enable did not assert line_enabled");
    // Operator presses 2741 ATTN key
    t2741_attn = 1'b1; @(posedge clk); #1; t2741_attn = 1'b0;
    // Wait for Write "LOGON:" and Read to unlock 2741 keyboard
    repeat (200) @(posedge clk);
    check(t2741_kbd_unlk, "2702 Read did not unlock 2741 keyboard");
    // Operator types "CMS" (C3 D4 E2) and presses Return (rx_eob)
    t2741_rx_push = 1'b1; t2741_rx_data = 8'hC3; @(posedge clk);
    t2741_rx_data = 8'hD4; @(posedge clk);
    t2741_rx_data = 8'hE2; @(posedge clk);
    t2741_rx_push = 1'b0; t2741_rx_eob = 1'b1; @(posedge clk); #1; t2741_rx_eob = 1'b0;
    repeat (300) @(posedge clk);

    check(mem[13'h0A9][31:24] === (US_ATTN | US_CE | US_DE),
          "2702 Prepare+ATTN did not report ATTN|CE|DE in CSW");
    check(t2741_cap_len == 8, "2741 did not receive 8 output bytes ('LOGON:OK')");
    check({t2741_cap[0], t2741_cap[1], t2741_cap[2], t2741_cap[3]} === 32'hD3D6_C7D6 &&
          {t2741_cap[4], t2741_cap[5], t2741_cap[6], t2741_cap[7]} === 32'hD57A_D6D2,
          "2741 output bytes do not match 'LOGON:OK'");
    check(t2741_eob_seen, "2702 Write did not pulse tx_eob");
    check(t2741_brk_seen, "2702 Write Break did not pulse tx_break");
    check_word(24'h00_0280, 32'hC3D4_E200, "2702 Read did not store 'CMS' into core storage");
    check(!t2741_enabled, "2702 Disable did not drop line_enabled");

    if (errors == 0) begin
      $display("IBM S360 M16 PERIPHERAL TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 M16 PERIPHERAL TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "peripheral testbench failures");
    end
  end

  initial begin
    #500_000;
    $display("FAIL: peripheral testbench watchdog timeout");
    $fatal(1, "timeout");
  end

endmodule
