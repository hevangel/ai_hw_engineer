// IBM System/360 — Parameterized Multi-Channel System Chassis.
//
// Reusable system integration top-level for System/360 models 22 through 195:
//   - Shared ibm_s360_cpu + Channel Subsystem
//   - Configurable core storage size (MEM_WORDS power-of-2 array, MEM_SIZE_BYTES
//     architectural bound up to 128 KiB / 64 storage-key blocks)
//   - Optional Model 85/195 write-through High-Speed Buffer Storage (ENABLE_CACHE)
//   - 9-device multiplexer (DEV_EN_MASK enables per-model channel/device population):
//       Slot 0: 0x00C (Ch 0) IBM 2540 Card Reader
//       Slot 1: 0x00D (Ch 0) IBM 2540 Card Punch
//       Slot 2: 0x00E (Ch 0) IBM 1403-N1 Line Printer
//       Slot 3: 0x01F (Ch 0) IBM 1052-7 Operator Console
//       Slot 4: 0x190 (Ch 1) IBM 2311 Disk Drive #0 (SYSRES)
//       Slot 5: 0x191 (Ch 1) IBM 2311 Disk Drive #1 (WORK01)
//       Slot 6: 0x280 (Ch 2) IBM 2400 Magnetic Tape #0
//       Slot 7: 0x281 (Ch 2) IBM 2400 Magnetic Tape #1
//       Slot 8: 0x040 (Ch 0) IBM 2702 TCU / IBM 2741 Terminal
//   - Full 20xx Operator Control Panel (SYSTEM RESET, LOAD, START, STOP,
//     INTERRUPT, ADDRESS/DATA display & store, status lamps) and interval timer.

`ifndef IBM_S360_SYS_CHASSIS_SV
`define IBM_S360_SYS_CHASSIS_SV

`timescale 1ns/1ps

module ibm_s360_sys_chassis #(
    parameter int          MEM_WORDS      = 32768,
    parameter logic [23:0] MEM_SIZE_BYTES = 24'h02_0000,
    parameter logic [8:0]  DEV_EN_MASK    = 9'b1_1111_1111,
    parameter bit          ENABLE_CACHE   = 1'b0,
    parameter int          CACHE_LINES    = 64,
    parameter int          TAPE_BYTES     = 524288,
    parameter int          TIMER_PERIOD   = 10000
) (
    input  logic        clk,
    input  logic        rst_n,

    // Operator Control Panel
    input  logic        panel_sys_reset_pulse,
    input  logic        panel_load_pulse,
    input  logic [10:0] panel_load_unit,
    input  logic        panel_start_pulse,
    input  logic        panel_stop_pulse,
    input  logic        panel_ext_int_pulse,
    input  logic [23:0] panel_addr,
    input  logic [31:0] panel_data_in,
    input  logic        panel_store_btn,
    output logic [31:0] panel_data_out,

    // Status Lamps & Observability
    output logic        lamp_system,
    output logic        lamp_manual,
    output logic        lamp_wait,
    output logic        lamp_load,
    output logic [63:0] psw,
    output logic [511:0] gpr_dbg,
    output logic [255:0] fpr_dbg,
    output logic        retire,
    output logic [23:0] retire_ia,

    // Optional High-Speed Buffer Storage telemetry (Model 85 / 195)
    output logic [31:0] cache_hit_count,
    output logic [31:0] cache_miss_count,

    // Channel 0: 2540 Reader (0x00C), 2540 Punch (0x00D), 1403 (0x00E), 1052 (0x01F)
    input  logic        cr_online,
    input  logic        cr_eof_key,
    input  logic        cr_wr_en,
    input  logic [7:0]  cr_wr_data,
    input  logic        cr_commit,
    output logic [2:0]  cr_cards_queued,

    input  logic        cp_online,
    output logic        cp_punch_valid,
    output logic [7:0]  cp_punch_data,
    output logic        cp_punch_done,

    input  logic        prt_online,
    output logic        prt_valid,
    output logic [7:0]  prt_data,
    output logic        prt_eol,
    output logic [1:0]  prt_space_lines,
    output logic        prt_form_feed,

    input  logic        con_online,
    output logic        con_tx_valid,
    output logic [7:0]  con_tx_data,
    output logic        con_tx_cr,
    output logic        con_alarm,
    output logic        con_proceed_lamp,
    input  logic        con_rx_push,
    input  logic [7:0]  con_rx_data,
    input  logic        con_rx_commit,

    // Channel 0: 2702 TCU / 2741 Terminal (0x040)
    input  logic        t2741_online,
    output logic        t2741_line_enabled,
    output logic        t2741_kbd_unlocked,
    output logic        t2741_tx_valid,
    output logic [7:0]  t2741_tx_data,
    output logic        t2741_tx_eob,
    output logic        t2741_tx_break,
    input  logic        t2741_rx_push,
    input  logic [7:0]  t2741_rx_data,
    input  logic        t2741_rx_eob,
    input  logic        t2741_attn_key,

    // Channel 1: Dual 2311 Disk Drives (0x190, 0x191)
    input  logic        disk0_online,
    output logic [19:0] disk0_addr,
    output logic        disk0_we,
    output logic [7:0]  disk0_wdata,
    input  logic [7:0]  disk0_rdata,

    input  logic        disk1_online,
    output logic [19:0] disk1_addr,
    output logic        disk1_we,
    output logic [7:0]  disk1_wdata,
    input  logic [7:0]  disk1_rdata,

    // Channel 2: Dual 2400 Tape Drives (0x280, 0x281)
    input  logic        tape0_online,
    input  logic        tape0_write_ring,
    output logic        tape0_at_load_pt,
    output logic        tape0_unload_pulse,
    output logic [19:0] tape0_cur_pos,
    output logic [19:0] tape0_addr,
    output logic        tape0_we,
    output logic [7:0]  tape0_wdata,
    input  logic [7:0]  tape0_rdata,

    input  logic        tape1_online,
    input  logic        tape1_write_ring,
    output logic        tape1_at_load_pt,
    output logic        tape1_unload_pulse,
    output logic [19:0] tape1_cur_pos,
    output logic [19:0] tape1_addr,
    output logic        tape1_we,
    output logic [7:0]  tape1_wdata,
    input  logic [7:0]  tape1_rdata
);

  localparam int ADDR_W = $clog2(MEM_WORDS);
  localparam int N_DEVS = 9;

  // ---------------------------------------------------------------------------
  // Operator Control Panel & Interval Timer
  // ---------------------------------------------------------------------------
  logic        cpu_run_q;
  logic [1:0]  load_rst_cnt_q;
  logic        ipl_req_q;
  logic [10:0] ipl_unit_q;
  logic        ipl_active;
  logic        ipl_failed;
  logic        cpu_stopped;
  logic        io_ch_busy;
  logic        in_wait_state;

  logic [31:0] timer_cnt_q;
  logic        timer_irq_q;
  logic        timer_tick;
  assign timer_tick = (TIMER_PERIOD > 0) && cpu_run_q && !ipl_active &&
                      (timer_cnt_q == 32'(TIMER_PERIOD - 1));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cpu_run_q      <= 1'b0;
      load_rst_cnt_q <= 2'd0;
      ipl_req_q      <= 1'b0;
      ipl_unit_q     <= 11'h190;
      timer_cnt_q    <= 32'd0;
      timer_irq_q    <= 1'b0;
    end else begin
      ipl_req_q   <= 1'b0;
      timer_irq_q <= 1'b0;

      if (panel_sys_reset_pulse) begin
        cpu_run_q      <= 1'b0;
        load_rst_cnt_q <= 2'd0;
        timer_cnt_q    <= 32'd0;
      end else if (panel_load_pulse) begin
        cpu_run_q      <= 1'b1;
        ipl_unit_q     <= panel_load_unit;
        load_rst_cnt_q <= 2'd2;
        timer_cnt_q    <= 32'd0;
      end else if (load_rst_cnt_q != 2'd0) begin
        load_rst_cnt_q <= load_rst_cnt_q - 2'd1;
        if (load_rst_cnt_q == 2'd1) begin
          ipl_req_q <= 1'b1;
        end
      end else begin
        if (panel_stop_pulse) begin
          cpu_run_q <= 1'b0;
        end else if (panel_start_pulse) begin
          cpu_run_q <= 1'b1;
        end
      end

      if (TIMER_PERIOD > 0 && cpu_run_q && !ipl_active) begin
        if (timer_cnt_q == 32'(TIMER_PERIOD - 1)) begin
          timer_cnt_q <= 32'd0;
          if (!core_mem[20][31] && ((core_mem[20] - 32'h0000_0100) & 32'h8000_0000) != 32'd0) begin
            timer_irq_q <= 1'b1;
          end
        end else begin
          timer_cnt_q <= timer_cnt_q + 32'd1;
        end
      end
    end
  end

  logic sys_reset_sig;
  assign sys_reset_sig = panel_sys_reset_pulse || (load_rst_cnt_q != 2'd0);

  logic dev_rst_n;
  assign dev_rst_n = rst_n && !sys_reset_sig;

  assign lamp_load   = ipl_active || ipl_failed || (load_rst_cnt_q != 2'd0);
  assign lamp_wait   = cpu_run_q && in_wait_state && !ipl_failed;
  assign lamp_system = cpu_run_q && !in_wait_state && !ipl_failed;
  assign lamp_manual = !cpu_run_q || ipl_failed;

  // ---------------------------------------------------------------------------
  // Core Main Storage + Optional High-Speed Buffer Storage (Cache)
  // ---------------------------------------------------------------------------
  logic [31:0] core_mem [0:MEM_WORDS-1];

  logic [23:0] cpu_mem_addr;
  logic        cpu_mem_we;
  logic [31:0] cpu_mem_wdata;
  logic [3:0]  cpu_mem_wbe;
  logic [31:0] cpu_mem_rdata;

  /* verilator lint_off UNUSEDSIGNAL */
  logic [23:0] main_mem_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  logic        main_mem_we;
  logic [31:0] main_mem_wdata;
  logic [3:0]  main_mem_wbe;
  logic [31:0] main_mem_rdata;

  logic panel_addr_valid;
  assign panel_addr_valid = (panel_addr < MEM_SIZE_BYTES) && (panel_addr[1:0] == 2'b00);

  assign main_mem_rdata = core_mem[main_mem_addr[ADDR_W+1:2]];
  assign panel_data_out = panel_addr_valid ? core_mem[panel_addr[ADDR_W+1:2]] : 32'd0;

  logic panel_write_pulse;
  assign panel_write_pulse = rst_n && !cpu_run_q && panel_store_btn && panel_addr_valid;

  always_ff @(posedge clk) begin
    if (panel_write_pulse) begin
      core_mem[panel_addr[ADDR_W+1:2]] <= panel_data_in;
    end else if (rst_n && main_mem_we) begin
      for (int b = 0; b < 4; b++) begin
        if (main_mem_wbe[b]) begin
          core_mem[main_mem_addr[ADDR_W+1:2]][8*b +: 8] <= main_mem_wdata[8*b +: 8];
        end
      end
    end else if (rst_n && timer_tick && (MEM_WORDS > 20)) begin
      core_mem[20] <= core_mem[20] - 32'h0000_0100;
    end
  end

  generate
    if (ENABLE_CACHE) begin : gen_cache
      /* verilator lint_off UNUSEDSIGNAL */
      logic cache_hit_unused;
      /* verilator lint_on UNUSEDSIGNAL */
      ibm_s360_cache #(.LINES(CACHE_LINES)) u_cache (
          .clk        (clk),
          .rst_n      (rst_n),
          .flush      (sys_reset_sig || panel_write_pulse || timer_tick),
          .count_en   (cpu_run_q && !in_wait_state && !ipl_active),
          .req_addr   (cpu_mem_addr),
          .req_we     (cpu_mem_we),
          .req_wdata  (cpu_mem_wdata),
          .req_wbe    (cpu_mem_wbe),
          .resp_rdata (cpu_mem_rdata),
          .cache_hit  (cache_hit_unused),
          .hit_count  (cache_hit_count),
          .miss_count (cache_miss_count),
          .mem_addr   (main_mem_addr),
          .mem_we     (main_mem_we),
          .mem_wdata  (main_mem_wdata),
          .mem_wbe    (main_mem_wbe),
          .mem_rdata  (main_mem_rdata)
      );
    end else begin : gen_nocache
      assign main_mem_addr    = cpu_mem_addr;
      assign main_mem_we      = cpu_mem_we;
      assign main_mem_wdata   = cpu_mem_wdata;
      assign main_mem_wbe     = cpu_mem_wbe;
      assign cpu_mem_rdata    = main_mem_rdata;
      assign cache_hit_count  = 32'd0;
      assign cache_miss_count = 32'd0;
    end
  endgenerate

  // ---------------------------------------------------------------------------
  // Shared IBM System/360 CPU + Channel Subsystem
  // ---------------------------------------------------------------------------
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

  /* verilator lint_off UNUSEDSIGNAL */
  logic        ovf_pending_unused;
  logic [15:0] int_code_dbg_unused;
  logic        int_taken_unused;
  logic [3:0]  retire_len_unused;
  logic        cpu_stopped_unused;
  assign cpu_stopped_unused = cpu_stopped;
  /* verilator lint_on UNUSEDSIGNAL */

  ibm_s360_cpu #(
      .RESET_IA       (24'h00_0100),
      .MEM_SIZE_BYTES (MEM_SIZE_BYTES)
  ) u_cpu (
      .clk               (clk),
      .rst_n             (rst_n),
      .sys_reset         (sys_reset_sig),
      .stop_req          (!cpu_run_q),
      .ext_timer_req     (timer_irq_q),
      .ext_int_key_req   (panel_ext_int_pulse),
      .ipl_req           (ipl_req_q),
      .ipl_dev_addr      (ipl_unit_q),
      .ipl_active        (ipl_active),
      .ipl_failed        (ipl_failed),
      .stopped           (cpu_stopped),
      .io_ch_busy        (io_ch_busy),
      .io_chan_present   (io_chan_present),
      .io_dev_present    (io_dev_present),
      .io_dev_ready      (io_dev_ready),
      .io_dev_addr       (io_dev_addr),
      .io_cmd_valid      (io_cmd_valid),
      .io_cmd_code       (io_cmd_code),
      .io_wr_valid       (io_wr_valid),
      .io_wr_data        (io_wr_data),
      .io_wr_ready       (io_wr_ready),
      .io_rd_req         (io_rd_req),
      .io_rd_valid       (io_rd_valid),
      .io_rd_data        (io_rd_data),
      .io_rd_eof         (io_rd_eof),
      .io_dev_done       (io_dev_done),
      .io_dev_status     (io_dev_status),
      .io_halt_req       (io_halt_req),
      .key_we            (1'b0),
      .key_block         (6'd0),
      .key_data          (4'd0),
      .key_fetch_protect (1'b0),
      .mem_addr          (cpu_mem_addr),
      .mem_we            (cpu_mem_we),
      .mem_wdata         (cpu_mem_wdata),
      .mem_wbe           (cpu_mem_wbe),
      .mem_rdata         (cpu_mem_rdata),
      .psw               (psw),
      .ovf_pending       (ovf_pending_unused),
      .int_code_dbg      (int_code_dbg_unused),
      .int_taken         (int_taken_unused),
      .in_wait_state     (in_wait_state),
      .retire            (retire),
      .retire_ia         (retire_ia),
      .retire_len        (retire_len_unused),
      .gpr_dbg           (gpr_dbg),
      .fpr_dbg           (fpr_dbg)
  );

  // ---------------------------------------------------------------------------
  // 9-Device Channel Multiplexer
  // ---------------------------------------------------------------------------
  logic [N_DEVS-1:0]   dev_ready;
  logic [N_DEVS-1:0]   dev_cmd_valid;
  logic [7:0]          dev_cmd_code;
  logic [N_DEVS-1:0]   dev_wr_valid;
  logic [7:0]          dev_wr_data;
  logic [N_DEVS-1:0]   dev_wr_ready;
  logic [N_DEVS-1:0]   dev_rd_req;
  logic [N_DEVS-1:0]   dev_rd_valid;
  logic [N_DEVS*8-1:0] dev_rd_data;
  logic [N_DEVS-1:0]   dev_rd_eof;
  logic [N_DEVS-1:0]   dev_done;
  logic [N_DEVS*8-1:0] dev_status;
  logic [N_DEVS-1:0]   dev_halt_req;

  ibm_s360_dev_mux #(.N_DEVS(N_DEVS)) u_mux (
      .clk             (clk),
      .rst_n           (dev_rst_n),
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
      .dev_en          (DEV_EN_MASK),
      .dev_addr_cfg    ({11'h040, 11'h281, 11'h280, 11'h191, 11'h190,
                         11'h01F, 11'h00E, 11'h00D, 11'h00C}),
      .dev_ready       (dev_ready),
      .dev_cmd_valid   (dev_cmd_valid),
      .dev_cmd_code    (dev_cmd_code),
      .dev_wr_valid    (dev_wr_valid),
      .dev_wr_data     (dev_wr_data),
      .dev_wr_ready    (dev_wr_ready),
      .dev_rd_req      (dev_rd_req),
      .dev_rd_valid    (dev_rd_valid),
      .dev_rd_data     (dev_rd_data),
      .dev_rd_eof      (dev_rd_eof),
      .dev_done        (dev_done),
      .dev_status      (dev_status),
      .dev_halt_req    (dev_halt_req)
  );

  // Slot 0: IBM 2540 Card Reader (0x00C)
  /* verilator lint_off UNUSEDSIGNAL */
  logic       cr_punch_valid_u, cr_punch_done_u;
  logic [7:0] cr_punch_data_u;
  logic [2:0] cp_cards_u;
  /* verilator lint_on UNUSEDSIGNAL */

  ibm_s360_2540 #(.IS_PUNCH(1'b0)) u_2540_rd (
      .clk           (clk),
      .rst_n         (rst_n),
      .sys_reset     (sys_reset_sig),
      .dev_ready     (dev_ready[0]),
      .dev_cmd_valid (dev_cmd_valid[0]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[0]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[0]),
      .dev_rd_req    (dev_rd_req[0]),
      .dev_rd_valid  (dev_rd_valid[0]),
      .dev_rd_data   (dev_rd_data[7:0]),
      .dev_rd_eof    (dev_rd_eof[0]),
      .dev_done      (dev_done[0]),
      .dev_status    (dev_status[7:0]),
      .dev_halt_req  (dev_halt_req[0]),
      .online        (cr_online),
      .eof_key       (cr_eof_key),
      .card_wr_en    (cr_wr_en),
      .card_wr_data  (cr_wr_data),
      .card_commit   (cr_commit),
      .cards_queued  (cr_cards_queued),
      .punch_valid   (cr_punch_valid_u),
      .punch_data    (cr_punch_data_u),
      .punch_done    (cr_punch_done_u)
  );

  // Slot 1: IBM 2540 Card Punch (0x00D)
  ibm_s360_2540 #(.IS_PUNCH(1'b1)) u_2540_pch (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[1]),
      .dev_cmd_valid (dev_cmd_valid[1]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[1]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[1]),
      .dev_rd_req    (dev_rd_req[1]),
      .dev_rd_valid  (dev_rd_valid[1]),
      .dev_rd_data   (dev_rd_data[15:8]),
      .dev_rd_eof    (dev_rd_eof[1]),
      .dev_done      (dev_done[1]),
      .dev_status    (dev_status[15:8]),
      .dev_halt_req  (dev_halt_req[1]),
      .online        (cp_online),
      .eof_key       (1'b0),
      .card_wr_en    (1'b0),
      .card_wr_data  (8'd0),
      .card_commit   (1'b0),
      .cards_queued  (cp_cards_u),
      .punch_valid   (cp_punch_valid),
      .punch_data    (cp_punch_data),
      .punch_done    (cp_punch_done)
  );

  // Slot 2: IBM 1403-N1 Line Printer (0x00E)
  ibm_s360_1403 u_1403 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[2]),
      .dev_cmd_valid (dev_cmd_valid[2]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[2]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[2]),
      .dev_rd_req    (dev_rd_req[2]),
      .dev_rd_valid  (dev_rd_valid[2]),
      .dev_rd_data   (dev_rd_data[23:16]),
      .dev_rd_eof    (dev_rd_eof[2]),
      .dev_done      (dev_done[2]),
      .dev_status    (dev_status[23:16]),
      .dev_halt_req  (dev_halt_req[2]),
      .online        (prt_online),
      .prt_valid     (prt_valid),
      .prt_data      (prt_data),
      .prt_eol       (prt_eol),
      .prt_space     (prt_space_lines),
      .prt_ff        (prt_form_feed)
  );

  // Slot 3: IBM 1052-7 Operator Console (0x01F)
  ibm_s360_1052 u_1052 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[3]),
      .dev_cmd_valid (dev_cmd_valid[3]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[3]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[3]),
      .dev_rd_req    (dev_rd_req[3]),
      .dev_rd_valid  (dev_rd_valid[3]),
      .dev_rd_data   (dev_rd_data[31:24]),
      .dev_rd_eof    (dev_rd_eof[3]),
      .dev_done      (dev_done[3]),
      .dev_status    (dev_status[31:24]),
      .dev_halt_req  (dev_halt_req[3]),
      .online        (con_online),
      .tx_valid      (con_tx_valid),
      .tx_data       (con_tx_data),
      .tx_cr         (con_tx_cr),
      .alarm_pulse   (con_alarm),
      .proceed_lamp  (con_proceed_lamp),
      .rx_push       (con_rx_push),
      .rx_data       (con_rx_data),
      .rx_commit     (con_rx_commit)
  );

  // Slot 4: IBM 2311 Disk Drive #0 (0x190)
  ibm_s360_2311 u_2311_0 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .ch_busy       (io_ch_busy),
      .dev_ready     (dev_ready[4]),
      .dev_cmd_valid (dev_cmd_valid[4]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[4]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[4]),
      .dev_rd_req    (dev_rd_req[4]),
      .dev_rd_valid  (dev_rd_valid[4]),
      .dev_rd_data   (dev_rd_data[39:32]),
      .dev_rd_eof    (dev_rd_eof[4]),
      .dev_done      (dev_done[4]),
      .dev_status    (dev_status[39:32]),
      .dev_halt_req  (dev_halt_req[4]),
      .online        (disk0_online),
      .disk_addr     (disk0_addr),
      .disk_we       (disk0_we),
      .disk_wdata    (disk0_wdata),
      .disk_rdata    (disk0_rdata)
  );

  // Slot 5: IBM 2311 Disk Drive #1 (0x191)
  ibm_s360_2311 u_2311_1 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .ch_busy       (io_ch_busy),
      .dev_ready     (dev_ready[5]),
      .dev_cmd_valid (dev_cmd_valid[5]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[5]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[5]),
      .dev_rd_req    (dev_rd_req[5]),
      .dev_rd_valid  (dev_rd_valid[5]),
      .dev_rd_data   (dev_rd_data[47:40]),
      .dev_rd_eof    (dev_rd_eof[5]),
      .dev_done      (dev_done[5]),
      .dev_status    (dev_status[47:40]),
      .dev_halt_req  (dev_halt_req[5]),
      .online        (disk1_online),
      .disk_addr     (disk1_addr),
      .disk_we       (disk1_we),
      .disk_wdata    (disk1_wdata),
      .disk_rdata    (disk1_rdata)
  );

  // Slot 6: IBM 2400 Magnetic Tape #0 (0x280)
  ibm_s360_2400 #(.TAPE_BYTES(TAPE_BYTES)) u_2400_0 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[6]),
      .dev_cmd_valid (dev_cmd_valid[6]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[6]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[6]),
      .dev_rd_req    (dev_rd_req[6]),
      .dev_rd_valid  (dev_rd_valid[6]),
      .dev_rd_data   (dev_rd_data[55:48]),
      .dev_rd_eof    (dev_rd_eof[6]),
      .dev_done      (dev_done[6]),
      .dev_status    (dev_status[55:48]),
      .dev_halt_req  (dev_halt_req[6]),
      .online        (tape0_online),
      .write_ring    (tape0_write_ring),
      .at_load_pt    (tape0_at_load_pt),
      .unload_pulse  (tape0_unload_pulse),
      .cur_pos       (tape0_cur_pos),
      .tape_addr     (tape0_addr),
      .tape_we       (tape0_we),
      .tape_wdata    (tape0_wdata),
      .tape_rdata    (tape0_rdata)
  );

  // Slot 7: IBM 2400 Magnetic Tape #1 (0x281)
  ibm_s360_2400 #(.TAPE_BYTES(TAPE_BYTES)) u_2400_1 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[7]),
      .dev_cmd_valid (dev_cmd_valid[7]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[7]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[7]),
      .dev_rd_req    (dev_rd_req[7]),
      .dev_rd_valid  (dev_rd_valid[7]),
      .dev_rd_data   (dev_rd_data[63:56]),
      .dev_rd_eof    (dev_rd_eof[7]),
      .dev_done      (dev_done[7]),
      .dev_status    (dev_status[63:56]),
      .dev_halt_req  (dev_halt_req[7]),
      .online        (tape1_online),
      .write_ring    (tape1_write_ring),
      .at_load_pt    (tape1_at_load_pt),
      .unload_pulse  (tape1_unload_pulse),
      .cur_pos       (tape1_cur_pos),
      .tape_addr     (tape1_addr),
      .tape_we       (tape1_we),
      .tape_wdata    (tape1_wdata),
      .tape_rdata    (tape1_rdata)
  );

  // Slot 8: IBM 2702 TCU / IBM 2741 Terminal (0x040)
  ibm_s360_2702 u_2702 (
      .clk           (clk),
      .rst_n         (dev_rst_n),
      .dev_ready     (dev_ready[8]),
      .dev_cmd_valid (dev_cmd_valid[8]),
      .dev_cmd_code  (dev_cmd_code),
      .dev_wr_valid  (dev_wr_valid[8]),
      .dev_wr_data   (dev_wr_data),
      .dev_wr_ready  (dev_wr_ready[8]),
      .dev_rd_req    (dev_rd_req[8]),
      .dev_rd_valid  (dev_rd_valid[8]),
      .dev_rd_data   (dev_rd_data[71:64]),
      .dev_rd_eof    (dev_rd_eof[8]),
      .dev_done      (dev_done[8]),
      .dev_status    (dev_status[71:64]),
      .dev_halt_req  (dev_halt_req[8]),
      .online        (t2741_online),
      .line_enabled  (t2741_line_enabled),
      .kbd_unlocked  (t2741_kbd_unlocked),
      .tx_valid      (t2741_tx_valid),
      .tx_data       (t2741_tx_data),
      .tx_eob        (t2741_tx_eob),
      .tx_break      (t2741_tx_break),
      .rx_push       (t2741_rx_push),
      .rx_data       (t2741_rx_data),
      .rx_eob        (t2741_rx_eob),
      .attn_key      (t2741_attn_key)
  );

endmodule

`endif
