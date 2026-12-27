// PDP-8 (1965) reconstruction: CPU, 4K core, console and front panel.
`timescale 1ns/1ps
module pdp8_top (
    input  logic        clk_i,
    input  logic        rst_n_i,
    // front panel
    input  logic [11:0] sw_i,
    input  logic        key_load_addr_i,
    input  logic        key_examine_i,
    input  logic        key_deposit_i,
    input  logic        key_start_i,
    input  logic        key_stop_i,
    input  logic        key_cont_i,
    input  logic        key_step_i,
    // lamps
    output logic [11:0] lamp_pc_o,
    output logic [11:0] lamp_ac_o,
    output logic [11:0] lamp_ma_o,
    output logic [11:0] lamp_mb_o,
    output logic [11:0] lamp_display_o,
    output logic        lamp_l_o,
    output logic        lamp_ion_o,
    output logic        lamp_run_o,
    // console
    input  logic [7:0]  kb_data_i,
    input  logic        kb_valid_i,
    output logic        kb_ready_o,
    output logic        kb_take_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_valid_o,
    input  logic [7:0]  ptr_data_i,
    input  logic        ptr_valid_i,
    output logic        ptr_take_o,
    output logic [7:0]  ptp_data_o,
    output logic        ptp_valid_o,
    input  logic        clk_tick_i,
    output logic [6:0]  lpt_data_o,
    output logic        lpt_valid_o,
    input  logic [1:0]  rx_att_i,
    output logic        rx_media_rd_o,
    output logic        rx_media_wr_o,
    output logic [18:0] rx_media_addr_o,
    output logic [7:0]  rx_media_wdata_o,
    input  logic [7:0]  rx_media_rdata_i,
    input  logic [3:0]  rk_att_i,
    output logic        rk_media_rd_o,
    output logic        rk_media_wr_o,
    output logic [22:0] rk_media_addr_o,
    output logic [15:0] rk_media_wdata_o,
    input  logic [15:0] rk_media_rdata_i,
    input  logic        mt_att_i,
    input  logic        mt_wrp_i,
    output logic        mt_tape_go_o,
    output logic [2:0]  mt_tape_cmd_o,
    output logic [15:0] mt_tape_len_o,
    input  logic        mt_tape_ack_i,
    input  logic [2:0]  mt_tape_res_i,
    input  logic [15:0] mt_tape_rlen_i,
    input  logic        mt_tape_eot_i,
    output logic [15:0] mt_tape_addr_o,
    output logic [7:0]  mt_tape_wdata_o,
    output logic        mt_tape_we_o,
    input  logic [7:0]  mt_tape_rdata_i,
    input  logic [7:0]  dt_att_i,         // TU56 units attached
    input  logic [7:0]  dt_wlk_i,         // TU56 units write-locked
    output logic [20:0] dt_media_addr_o,  // unit * 190146 + word
    input  logic [11:0] dt_media_rdata_i,
    output logic [11:0] dt_media_wdata_o,
    output logic        dt_media_we_o,
    // program load port (debug/bootstrap, not present on the original machine)
    input  logic        load_we_i,
    input  logic [11:0] load_addr_i,
    input  logic [11:0] load_data_i,
    // trace
    output logic [11:0] dbg_pc_o,
    output logic [11:0] dbg_ac_o,
    output logic        dbg_l_o,
    output logic        dbg_retire_o
);
  logic [11:0] cpu_raddr, cpu_waddr, cpu_wdata;
  logic        cpu_re, cpu_we;
  logic [11:0] mem_raddr, mem_waddr, mem_wdata;
  logic        mem_re, mem_we;
  logic [11:0] mem_rdata;

  logic [11:0] pc, ac, ma, mb, ir, y;
  logic        l, ion, run, retire;
  logic [1:0]  iot_ph;
  logic [11:0] iot_data;
  logic        iot_clr_ac, iot_data_we, iot_skip_con, iot_skip_per, iot_skip_rx, iot_skip, ion_set, iof_set, int_req_con, int_req_per, int_req_rx, int_req;
  logic [11:0] iot_data_con, iot_data_rx, iot_data_rk;
  logic        iot_data_we_rk, iot_clr_ac_rk, iot_skip_rk, int_req_rk;
  logic        dma_we, dma_re, dma_we_rk, dma_re_rk, dma_we_mt, dma_re_mt;
  logic [11:0] dma_waddr, dma_wdata, dma_raddr, dma_rdata;
  logic [11:0] dma_waddr_rk, dma_wdata_rk, dma_raddr_rk, dma_waddr_mt, dma_wdata_mt, dma_raddr_mt;
  logic [11:0] iot_data_mt, iot_data_dt;
  logic        iot_data_we_dt, iot_clr_ac_dt, iot_skip_dt, int_req_dt;
  logic        dma_we_dt, dma_re_dt, dt_hold, cpu_inst, cpu_bnd;
  logic [11:0] dma_waddr_dt, dma_wdata_dt, dma_raddr_dt;
  logic        iot_data_we_mt, iot_clr_ac_mt, iot_skip_mt, int_req_mt;
  logic        iot_data_we_con, iot_data_we_rx, iot_clr_ac_con, iot_clr_ac_rx;
  logic        l_clr, l_ld, l_val;

  logic        pc_we, master_clear, run_set, stop, step;
  logic [11:0] pc_out;
  logic [11:0] examine_addr, deposit_addr, deposit_data;
  logic        examine_re, deposit_we;
  logic [11:0] panel_display;

  pdp8_cpu u_cpu (
      .clk_i          (clk_i),
      .rst_n_i        (rst_n_i),
      .sw_i           (sw_i),
      .pc_we_i        (pc_we),
      .pc_in_i        (pc_out),
      .master_clear_i (master_clear),
      .run_set_i      (run_set),
      .stop_i         (stop),
      .step_i         (step),
      .mem_addr_o     (cpu_waddr),
      .mem_raddr_o    (cpu_raddr),
      .mem_re_o       (cpu_re),
      .mem_wdata_o    (cpu_wdata),
      .mem_we_o       (cpu_we),
      .mem_rdata_i    (mem_rdata),
      .ir_o           (ir),
      .iot_ph_o       (iot_ph),
      .y_o            (y),
      .iot_data_i     (iot_data),
      .iot_clr_ac_i   (iot_clr_ac),
      .iot_data_we_i  (iot_data_we),
      .iot_skip_i     (iot_skip),
      .ion_set_i      (ion_set),
      .iof_set_i      (iof_set),
      .l_clr_i        (l_clr),
      .l_ld_i         (l_ld),
      .l_val_i        (l_val),
      .int_req_i      (int_req),
      .pc_o           (pc),
      .ac_o           (ac),
      .ma_o           (ma),
      .mb_o           (mb),
      .l_o            (l),
      .ion_o          (ion),
      .run_o          (run),
      .retire_o       (retire),
      .hold_i         (dt_hold),
      .inst_o         (cpu_inst),
      .bnd_o          (cpu_bnd)
  );

  pdp8_console u_console (
      .clk_i          (clk_i),
      .rst_n_i        (rst_n_i),
      .ir_i           (ir),
      .iot_ph_i       (iot_ph),
      .y_i            (y),
      .iot_data_o     (iot_data_con),
      .iot_clr_ac_o   (iot_clr_ac_con),
      .iot_data_we_o  (iot_data_we_con),
      .iot_skip_o     (iot_skip_con),
      .ion_set_o      (ion_set),
      .iof_set_o      (iof_set),
      .ion_i          (ion),
      .l_i            (l),
      .l_clr_o        (l_clr),
      .l_ld_o         (l_ld),
      .l_val_o        (l_val),
      .int_req_o      (int_req_con),
      .kb_data_i      (kb_data_i),
      .kb_valid_i     (kb_valid_i),
      .kb_ready_o     (kb_ready_o),
      .kb_take_o      (kb_take_o),
      .tty_data_o     (tty_data_o),
      .tty_valid_o    (tty_valid_o),
      .ptr_data_i     (ptr_data_i),
      .ptr_valid_i    (ptr_valid_i),
      .ptr_take_o     (ptr_take_o),
      .ptp_data_o     (ptp_data_o),
      .ptp_valid_o    (ptp_valid_o)
  );

  pdp8_periph u_periph (
      .clk_i       (clk_i),
      .rst_n_i     (rst_n_i),
      .ir_i        (ir),
      .iot_ph_i    (iot_ph),
      .y_i         (y),
      .iot_skip_o  (iot_skip_per),
      .int_req_o   (int_req_per),
      .tick_i      (clk_tick_i),
      .lpt_data_o  (lpt_data_o),
      .lpt_valid_o (lpt_valid_o)
  );

  pdp8_rx u_rx (
      .clk_i         (clk_i),
      .rst_n_i       (rst_n_i),
      .ir_i          (ir),
      .iot_ph_i      (iot_ph),
      .y_i           (y),
      .iot_data_o    (iot_data_rx),
      .iot_data_we_o (iot_data_we_rx),
      .iot_clr_ac_o  (iot_clr_ac_rx),
      .iot_skip_o    (iot_skip_rx),
      .int_req_o     (int_req_rx),
      .att_i         (rx_att_i),
      .media_rd_o    (rx_media_rd_o),
      .media_wr_o    (rx_media_wr_o),
      .media_addr_o  (rx_media_addr_o),
      .media_wdata_o (rx_media_wdata_o),
      .media_rdata_i (rx_media_rdata_i)
  );

  pdp8_rk u_rk (
      .clk_i         (clk_i),
      .rst_n_i       (rst_n_i),
      .ir_i          (ir),
      .iot_ph_i      (iot_ph),
      .y_i           (y),
      .iot_data_o    (iot_data_rk),
      .iot_data_we_o (iot_data_we_rk),
      .iot_clr_ac_o  (iot_clr_ac_rk),
      .iot_skip_o    (iot_skip_rk),
      .int_req_o     (int_req_rk),
      .att_i         (rk_att_i),
      .dma_we_o      (dma_we_rk),
      .dma_waddr_o   (dma_waddr_rk),
      .dma_wdata_o   (dma_wdata_rk),
      .dma_re_o      (dma_re_rk),
      .dma_raddr_o   (dma_raddr_rk),
      .dma_rdata_i   (dma_rdata),
      .media_rd_o    (rk_media_rd_o),
      .media_wr_o    (rk_media_wr_o),
      .media_addr_o  (rk_media_addr_o),
      .media_wdata_o (rk_media_wdata_o),
      .media_rdata_i (rk_media_rdata_i)
  );

  pdp8_mt u_mt (
      .clk_i         (clk_i),
      .rst_n_i       (rst_n_i),
      .ir_i          (ir),
      .iot_ph_i      (iot_ph),
      .y_i           (y),
      .iot_data_o    (iot_data_mt),
      .iot_data_we_o (iot_data_we_mt),
      .iot_clr_ac_o  (iot_clr_ac_mt),
      .iot_skip_o    (iot_skip_mt),
      .int_req_o     (int_req_mt),
      .att_i         (mt_att_i),
      .wrp_i         (mt_wrp_i),
      .dma_we_o      (dma_we_mt),
      .dma_waddr_o   (dma_waddr_mt),
      .dma_wdata_o   (dma_wdata_mt),
      .dma_re_o      (dma_re_mt),
      .dma_raddr_o   (dma_raddr_mt),
      .dma_rdata_i   (dma_rdata),
      .tape_go_o     (mt_tape_go_o),
      .tape_cmd_o    (mt_tape_cmd_o),
      .tape_len_o    (mt_tape_len_o),
      .tape_ack_i    (mt_tape_ack_i),
      .tape_res_i    (mt_tape_res_i),
      .tape_rlen_i   (mt_tape_rlen_i),
      .tape_eot_i    (mt_tape_eot_i),
      .tape_addr_o   (mt_tape_addr_o),
      .tape_wdata_o  (mt_tape_wdata_o),
      .tape_we_o     (mt_tape_we_o),
      .tape_rdata_i  (mt_tape_rdata_i)
  );

  pdp8_dt u_dt (
      .clk_i         (clk_i),
      .rst_n_i       (rst_n_i),
      .ir_i          (ir),
      .iot_ph_i      (iot_ph),
      .y_i           (y),
      .iot_data_o    (iot_data_dt),
      .iot_data_we_o (iot_data_we_dt),
      .iot_clr_ac_o  (iot_clr_ac_dt),
      .iot_skip_o    (iot_skip_dt),
      .int_req_o     (int_req_dt),
      .inst_i        (cpu_inst),
      .bnd_i         (cpu_bnd),
      .hold_o        (dt_hold),
      .att_i         (dt_att_i),
      .wlk_i         (dt_wlk_i),
      .dma_we_o      (dma_we_dt),
      .dma_waddr_o   (dma_waddr_dt),
      .dma_wdata_o   (dma_wdata_dt),
      .dma_re_o      (dma_re_dt),
      .dma_raddr_o   (dma_raddr_dt),
      .dma_rdata_i   (dma_rdata),
      .media_addr_o  (dt_media_addr_o),
      .media_rdata_i (dt_media_rdata_i),
      .media_wdata_o (dt_media_wdata_o),
      .media_we_o    (dt_media_we_o)
  );

  // The disk and tape controllers share the core's DMA ports; they never
  // transfer at the same time in the supported configurations.
  assign dma_we    = dma_we_rk | dma_we_mt | dma_we_dt;
  assign dma_waddr = dma_we_dt ? dma_waddr_dt : dma_we_mt ? dma_waddr_mt : dma_waddr_rk;
  assign dma_wdata = dma_we_dt ? dma_wdata_dt : dma_we_mt ? dma_wdata_mt : dma_wdata_rk;
  assign dma_re    = dma_re_rk | dma_re_mt | dma_re_dt;
  assign dma_raddr = dma_re_dt ? dma_raddr_dt : dma_re_mt ? dma_raddr_mt : dma_raddr_rk;

  assign iot_skip    = iot_skip_con | iot_skip_per | iot_skip_rx | iot_skip_rk | iot_skip_mt | iot_skip_dt;
  assign int_req     = int_req_con | int_req_per | int_req_rx | int_req_rk | int_req_mt | int_req_dt;
  // Each device's read latch holds its last value; only the device that
  // asserts its data enable this cycle may drive the accumulator.
  assign iot_data    = (iot_data_we_con ? iot_data_con : 12'd0) | (iot_data_we_rx ? iot_data_rx : 12'd0) |
                       (iot_data_we_rk ? iot_data_rk : 12'd0) | (iot_data_we_mt ? iot_data_mt : 12'd0) |
                       (iot_data_we_dt ? iot_data_dt : 12'd0);
  assign iot_data_we = iot_data_we_con | iot_data_we_rx | iot_data_we_rk | iot_data_we_mt | iot_data_we_dt;
  assign iot_clr_ac  = iot_clr_ac_con | iot_clr_ac_rx | iot_clr_ac_rk | iot_clr_ac_mt | iot_clr_ac_dt;

  pdp8_panel u_panel (
      .clk_i           (clk_i),
      .rst_n_i         (rst_n_i),
      .sw_i            (sw_i),
      .key_load_addr_i (key_load_addr_i),
      .key_examine_i   (key_examine_i),
      .key_deposit_i   (key_deposit_i),
      .key_start_i     (key_start_i),
      .key_stop_i      (key_stop_i),
      .key_cont_i      (key_cont_i),
      .key_step_i      (key_step_i),
      .pc_i            (pc),
      .mem_rdata_i     (mem_rdata),
      .pc_we_o         (pc_we),
      .pc_out_o        (pc_out),
      .master_clear_o  (master_clear),
      .run_set_o       (run_set),
      .stop_o          (stop),
      .step_o          (step),
      .examine_addr_o  (examine_addr),
      .examine_re_o    (examine_re),
      .deposit_addr_o  (deposit_addr),
      .deposit_data_o  (deposit_data),
      .deposit_we_o    (deposit_we),
      .display_o       (panel_display),
      .display_valid_o ()
  );

  assign lamp_display_o = panel_display;

  // Panel accesses win only while the processor is stopped (it asserts no
  // memory requests in the halt loop).
  assign mem_raddr = examine_re ? examine_addr : cpu_raddr;
  assign mem_re    = examine_re | cpu_re;
  assign mem_waddr = deposit_we ? deposit_addr : cpu_waddr;
  assign mem_wdata = deposit_we ? deposit_data : cpu_wdata;
  assign mem_we    = deposit_we | cpu_we;

  pdp8_core u_core (
      .clk_i       (clk_i),
      .raddr_i     (mem_raddr),
      .re_i        (mem_re),
      .waddr_i     (mem_waddr),
      .we_i        (mem_we),
      .wdata_i     (mem_wdata),
      .init_we_i   (load_we_i | dma_we),
      .init_addr_i (load_we_i ? load_addr_i : dma_waddr),
      .init_data_i (load_we_i ? load_data_i : dma_wdata),
      .dma_re_i    (dma_re),
      .dma_raddr_i (dma_raddr),
      .dma_rdata_o (dma_rdata),
      .rdata_o     (mem_rdata)
  );

  assign lamp_pc_o = pc;
  assign lamp_ac_o = ac;
  assign lamp_ma_o = ma;
  assign lamp_mb_o = mb;
  assign lamp_l_o  = l;
  assign lamp_ion_o = ion;
  assign lamp_run_o = run;

  assign dbg_pc_o     = pc;
  assign dbg_ac_o     = ac;
  assign dbg_l_o      = l;
  assign dbg_retire_o = retire;
endmodule
