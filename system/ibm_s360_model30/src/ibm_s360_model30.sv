// IBM System/360 Model 30 (2030F) — Complete Functional System Top-Level.
//
// Integrates the shared IBM System/360 CPU + Channel Subsystem with 64 KiB
// core main storage, the 2030 Operator Control Panel, a programmable interval
// timer, and a 6-device Channel 0/1 peripheral configuration:
//   Channel 0 (Multiplexer):
//     0x00C  IBM 2540 Card Reader
//     0x00D  IBM 2540 Card Punch
//     0x00E  IBM 1403-N1 Line Printer
//     0x01F  IBM 1052-7 Printer-Keyboard Operator Console
//   Channel 1 (Selector Channel 1):
//     0x180  IBM 2400 Magnetic Tape Unit / 2803 Tape Control (AWS-tape port)
//     0x190  IBM 2311 Disk Storage Drive / 2841 Control Unit (CKD disk port)

`ifndef IBM_S360_MODEL30_SV
`define IBM_S360_MODEL30_SV

`timescale 1ns/1ps

module ibm_s360_model30 #(
    parameter int          MEM_WORDS        = 16384, // 64 KiB (2030F)
    parameter logic [23:0] RESET_IA         = 24'h00_0100,
    parameter int          DISK_CYLS        = 4,
    parameter int          DISK_HEADS       = 2,
    parameter int          DISK_TRACK_BYTES = 1024,
    parameter int          TAPE_BYTES       = 16384,
    parameter logic [31:0] TIMER_PERIOD     = 32'd0  // 0 = timer disabled
) (
    input  logic         clk,
    input  logic         rst_n,

    // -------------------------------------------------------------------------
    // IBM 2030 Operator Control Panel
    // -------------------------------------------------------------------------
    input  logic         panel_sys_reset_pulse, // SYSTEM RESET (preserves core)
    input  logic         panel_load_pulse,      // LOAD (IPL from panel_load_unit)
    input  logic [10:0]  panel_load_unit,       // Load Unit thumbwheels (e.g. 00C, 180, 190)
    input  logic         panel_start_pulse,     // START
    input  logic         panel_stop_pulse,      // STOP (returns to MANUAL)
    input  logic         panel_ext_int_pulse,   // INTERRUPT key -> external interrupt
    input  logic [23:0]  panel_addr,            // Address switches (DISPLAY/ALTER)
    input  logic         panel_store_btn,       // ALTER storage (active in MANUAL)
    input  logic [31:0]  panel_data_in,         // Data switches for ALTER
    output logic [31:0]  panel_data_out,        // Storage DISPLAY readout

    // 2030 Panel Status Lamps & Architectural Observability
    output logic         lamp_system,
    output logic         lamp_manual,
    output logic         lamp_wait,
    output logic         lamp_load,
    output logic [63:0]  psw,
    output logic         retire,
    output logic [23:0]  retire_ia,
    output logic [3:0]   retire_len,
    output logic         int_taken,
    output logic [15:0]  int_code_dbg,
    output logic [511:0] gpr_dbg,
    output logic [255:0] fpr_dbg,

    // -------------------------------------------------------------------------
    // 0x00C: IBM 2540 Card Reader
    // -------------------------------------------------------------------------
    input  logic         cr_online,
    input  logic         cr_eof_key,
    input  logic         cr_wr_en,
    input  logic [7:0]   cr_wr_data,
    input  logic         cr_commit,
    output logic [2:0]   cr_cards_queued,

    // -------------------------------------------------------------------------
    // 0x00D: IBM 2540 Card Punch
    // -------------------------------------------------------------------------
    input  logic         cp_online,
    output logic         cp_punch_valid,
    output logic [7:0]   cp_punch_data,
    output logic         cp_punch_done,

    // -------------------------------------------------------------------------
    // 0x00E: IBM 1403 Line Printer
    // -------------------------------------------------------------------------
    input  logic         prt_online,
    output logic         prt_valid,
    output logic [7:0]   prt_data,
    output logic         prt_eol,
    output logic [1:0]   prt_space,
    output logic         prt_ff,

    // -------------------------------------------------------------------------
    // 0x01F: IBM 1052 Operator Console
    // -------------------------------------------------------------------------
    input  logic         con_online,
    output logic         con_tx_valid,
    output logic [7:0]   con_tx_data,
    output logic         con_tx_cr,
    output logic         con_alarm_pulse,
    output logic         con_proceed_lamp,
    input  logic         con_rx_push,
    input  logic [7:0]   con_rx_data,
    input  logic         con_rx_commit,

    // -------------------------------------------------------------------------
    // 0x180: IBM 2400 Magnetic Tape / 2803 Control Unit (AWS backing store)
    // -------------------------------------------------------------------------
    input  logic         tape_online,
    input  logic         tape_write_ring,
    output logic         tape_at_load_pt,
    output logic         tape_unload_pulse,
    output logic [19:0]  tape_cur_pos,
    output logic [19:0]  tape_addr,
    output logic         tape_we,
    output logic [7:0]   tape_wdata,
    input  logic [7:0]   tape_rdata,

    // -------------------------------------------------------------------------
    // 0x190: IBM 2311 Disk Drive / 2841 Control Unit (CKD backing store)
    // -------------------------------------------------------------------------
    input  logic         disk_online,
    output logic [19:0]  disk_addr,
    output logic         disk_we,
    output logic [7:0]   disk_wdata,
    input  logic [7:0]   disk_rdata
);

  localparam int MEM_SIZE_BYTES = MEM_WORDS * 4;
  localparam int MEM_AW         = $clog2(MEM_WORDS);
  localparam int N_DEVS         = 6;

  // ---------------------------------------------------------------------------
  // 2030 Operator Control Panel Sequencer (MANUAL / SYSTEM / LOAD-IPL)
  // ---------------------------------------------------------------------------
  logic        cpu_run_q;
  logic [1:0]  load_rst_cnt_q;
  logic [1:0]  load_req_cnt_q;
  logic [10:0] load_unit_q;
  logic [31:0] timer_cnt_q;
  logic        timer_tick;
  logic        timer_irq_q;

  assign timer_tick = (TIMER_PERIOD != 32'd0) && cpu_run_q && !ipl_active && !ipl_failed &&
                      (timer_cnt_q + 32'd1 == TIMER_PERIOD);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cpu_run_q      <= 1'b0;
      load_rst_cnt_q <= 2'd0;
      load_req_cnt_q <= 2'd0;
      load_unit_q    <= 11'h00C;
      timer_cnt_q    <= 32'd0;
      timer_irq_q    <= 1'b0;
    end else begin
      timer_irq_q <= 1'b0;
      if (TIMER_PERIOD != 32'd0 && cpu_run_q && !ipl_active && !ipl_failed) begin
        if (timer_cnt_q + 32'd1 == TIMER_PERIOD) begin
          timer_cnt_q <= 32'd0;
          // A22-6821-7 pp. 17, 81: timer at 0x50 decrements bit 23 (0x100);
          // external interruption (0x0080) fires when sign transitions 0 -> 1.
          if (!core_mem[20][31] && (core_mem[20] - 32'h0000_0100) >= 32'h8000_0000) begin
            timer_irq_q <= 1'b1;
          end
        end else begin
          timer_cnt_q <= timer_cnt_q + 32'd1;
        end
      end else begin
        timer_cnt_q <= 32'd0;
      end

      if (panel_sys_reset_pulse) begin
        cpu_run_q      <= 1'b0;
        load_rst_cnt_q <= 2'd0;
        load_req_cnt_q <= 2'd0;
      end else if (panel_load_pulse) begin
        // A22-6821-7 p. 123: LOAD performs a System Reset (preserving GPR/FPR
        // and card hopper) for 2 cycles, then asserts ipl_req for 2 cycles.
        cpu_run_q      <= 1'b1;
        load_unit_q    <= panel_load_unit;
        load_rst_cnt_q <= 2'd2;
        load_req_cnt_q <= 2'd2;
      end else begin
        if (load_rst_cnt_q != 2'd0) begin
          load_rst_cnt_q <= load_rst_cnt_q - 2'd1;
        end else if (load_req_cnt_q != 2'd0) begin
          load_req_cnt_q <= load_req_cnt_q - 2'd1;
        end

        if (panel_stop_pulse) begin
          cpu_run_q <= 1'b0;
        end else if (panel_start_pulse) begin
          cpu_run_q <= 1'b1;
        end
      end
    end
  end

  wire sys_reset_sig = panel_sys_reset_pulse || (load_rst_cnt_q != 2'd0);
  wire mux_rst_n     = rst_n && !sys_reset_sig;
  wire periph_rst_n  = rst_n && !sys_reset_sig;
  wire ipl_req_sig   = (load_rst_cnt_q == 2'd0) && (load_req_cnt_q != 2'd0);

  // ---------------------------------------------------------------------------
  // 64 KiB Core Main Storage (byte write-enables + MANUAL panel DISPLAY/ALTER)
  // ---------------------------------------------------------------------------
  logic [31:0] core_mem [0:MEM_WORDS-1];

  logic [23:0] mem_addr;
  logic        mem_we;
  logic [31:0] mem_wdata;
  logic [3:0]  mem_wbe;
  logic [31:0] mem_rdata;

  wire [MEM_AW-1:0] cpu_word_idx     = mem_addr[MEM_AW+1:2];
  wire [MEM_AW-1:0] panel_word_idx   = panel_addr[MEM_AW+1:2];
  wire              panel_addr_valid = (panel_addr < MEM_SIZE_BYTES[23:0]);
  wire              panel_addr_align = (panel_addr[1:0] == 2'b00);

  assign mem_rdata      = core_mem[cpu_word_idx];
  assign panel_data_out = panel_addr_valid ? core_mem[panel_word_idx] : 32'h0000_0000;

  always_ff @(posedge clk) begin
    if (!cpu_run_q && panel_store_btn && panel_addr_valid && panel_addr_align) begin
      core_mem[panel_word_idx] <= panel_data_in;
    end else begin
      if (mem_we) begin
        if (mem_wbe[0]) core_mem[cpu_word_idx][7:0]   <= mem_wdata[7:0];
        if (mem_wbe[1]) core_mem[cpu_word_idx][15:8]  <= mem_wdata[15:8];
        if (mem_wbe[2]) core_mem[cpu_word_idx][23:16] <= mem_wdata[23:16];
        if (mem_wbe[3]) core_mem[cpu_word_idx][31:24] <= mem_wdata[31:24];
      end
      // Update interval timer at location 0x50 (word 20) on timer tick unless CPU writes it.
      if (timer_tick && !(mem_we && (cpu_word_idx == MEM_AW'(20)))) begin
        core_mem[20] <= core_mem[20] - 32'h0000_0100;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Shared IBM System/360 CPU + Channel Subsystem
  // ---------------------------------------------------------------------------
  logic        ipl_active;
  logic        ipl_failed;
  logic        cpu_stopped;
  logic        io_ch_busy;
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
  logic        ovf_pending;
  logic        in_wait_state;

  ibm_s360_cpu #(
      .RESET_IA       (RESET_IA),
      .MEM_SIZE_BYTES (MEM_SIZE_BYTES[23:0])
  ) u_cpu (
      .clk               (clk),
      .rst_n             (rst_n),
      .sys_reset         (sys_reset_sig),
      .stop_req          (!cpu_run_q),
      .ext_timer_req     (timer_irq_q),
      .ext_int_key_req   (panel_ext_int_pulse),
      .ipl_req           (ipl_req_sig),
      .ipl_dev_addr      (load_unit_q),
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
      .mem_addr          (mem_addr),
      .mem_we            (mem_we),
      .mem_wdata         (mem_wdata),
      .mem_wbe           (mem_wbe),
      .mem_rdata         (mem_rdata),
      .psw               (psw),
      .ovf_pending       (ovf_pending),
      .int_code_dbg      (int_code_dbg),
      .int_taken         (int_taken),
      .in_wait_state     (in_wait_state),
      .retire            (retire),
      .retire_ia         (retire_ia),
      .retire_len        (retire_len),
      .gpr_dbg           (gpr_dbg),
      .fpr_dbg           (fpr_dbg)
  );

  assign lamp_system = cpu_run_q && !in_wait_state && !ipl_failed;
  assign lamp_manual = !cpu_run_q || ipl_failed;
  assign lamp_wait   = cpu_run_q && in_wait_state && !ipl_failed;
  assign lamp_load   = ipl_active || ipl_failed;

  // ---------------------------------------------------------------------------
  // 6-Device Channel Multiplexer (Ch 0: 00C, 00D, 00E, 01F; Ch 1: 180, 190)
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
      .rst_n           (mux_rst_n),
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
      .dev_en          (6'b111111),
      .dev_addr_cfg    ({11'h190, 11'h180, 11'h01F, 11'h00E, 11'h00D, 11'h00C}),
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

  // Slot 0: 0x00C — IBM 2540 Card Reader
  logic       cr_punch_valid_unused, cr_punch_done_unused;
  logic [7:0] cr_punch_data_unused;
  ibm_s360_2540 #(.IS_PUNCH(1'b0), .CARD_LEN(80)) u_2540_rd (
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
      .punch_valid   (cr_punch_valid_unused),
      .punch_data    (cr_punch_data_unused),
      .punch_done    (cr_punch_done_unused)
  );

  // Slot 1: 0x00D — IBM 2540 Card Punch
  logic [2:0] cp_cards_unused;
  ibm_s360_2540 #(.IS_PUNCH(1'b1), .CARD_LEN(80)) u_2540_pch (
      .clk           (clk),
      .rst_n         (periph_rst_n),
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
      .cards_queued  (cp_cards_unused),
      .punch_valid   (cp_punch_valid),
      .punch_data    (cp_punch_data),
      .punch_done    (cp_punch_done)
  );

  // Slot 2: 0x00E — IBM 1403-N1 Line Printer
  ibm_s360_1403 u_1403 (
      .clk           (clk),
      .rst_n         (periph_rst_n),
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
      .prt_space     (prt_space),
      .prt_ff        (prt_ff)
  );

  // Slot 3: 0x01F — IBM 1052-7 Operator Console
  ibm_s360_1052 u_1052 (
      .clk           (clk),
      .rst_n         (periph_rst_n),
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
      .alarm_pulse   (con_alarm_pulse),
      .proceed_lamp  (con_proceed_lamp),
      .rx_push       (con_rx_push),
      .rx_data       (con_rx_data),
      .rx_commit     (con_rx_commit)
  );

  // Slot 4: 0x180 — IBM 2400 Magnetic Tape / 2803 Control Unit
  ibm_s360_2400 #(.TAPE_BYTES(TAPE_BYTES)) u_2400 (
      .clk           (clk),
      .rst_n         (periph_rst_n),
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
      .online        (tape_online),
      .write_ring    (tape_write_ring),
      .at_load_pt    (tape_at_load_pt),
      .unload_pulse  (tape_unload_pulse),
      .cur_pos       (tape_cur_pos),
      .tape_addr     (tape_addr),
      .tape_we       (tape_we),
      .tape_wdata    (tape_wdata),
      .tape_rdata    (tape_rdata)
  );

  // Slot 5: 0x190 — IBM 2311 Disk Drive / 2841 Control Unit
  ibm_s360_2311 #(
      .NUM_CYLS    (DISK_CYLS),
      .NUM_HEADS   (DISK_HEADS),
      .TRACK_BYTES (DISK_TRACK_BYTES)
  ) u_2311 (
      .clk           (clk),
      .rst_n         (periph_rst_n),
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
      .online        (disk_online),
      .disk_addr     (disk_addr),
      .disk_we       (disk_we),
      .disk_wdata    (disk_wdata),
      .disk_rdata    (disk_rdata)
  );

  /* verilator lint_off UNUSEDSIGNAL */
  wire _unused_ok = &{1'b0, ovf_pending, cpu_stopped, mem_addr, panel_addr,
                      cr_punch_valid_unused, cr_punch_done_unused,
                      cr_punch_data_unused, cp_cards_unused};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule

`endif
