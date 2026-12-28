// Replacements for the parts of the machine outside the instruction proof.
// Core memory: the harness answers reads and watches writes through the host
// port. Devices: quiet, except the program flags, which live in pdp1_io.
module pdp1_memory (
    input  logic        clk_i,
    input  logic [4:0]  banks_i,
    input  logic [15:0] cpu_addr_i,
    input  logic [17:0] cpu_wdata_i,
    input  logic        cpu_we_i,
    output logic [17:0] cpu_rdata_o,
    input  logic [15:0] host_addr_i,
    input  logic [17:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [17:0] host_rdata_o
);
  assign cpu_rdata_o  = host_wdata_i;
  assign host_rdata_o = {17'd0, cpu_we_i};
endmodule

module pdp1_dt (
    input  logic clk_i, rst_n_i, inst_i, strobe_i,
    input  logic [4:0]  pulse_i,
    input  logic [17:0] io_i,
    output logic [17:0] data_o,
    output logic        due_o,
    input  logic        ph_a_i, ph_b_i,
    output logic        req_o,
    output logic [17:0] maddr_o,
    input  logic [17:0] mrdata_i,
    output logic [17:0] mwdata_o,
    output logic        mwe_o, csum_miss_o
);
  assign data_o = '0;
  assign due_o = 1'b0;
  assign req_o = 1'b0;
  assign maddr_o = '0;
  assign mwdata_o = '0;
  assign mwe_o = 1'b0;
  assign csum_miss_o = 1'b0;
endmodule

module pdp1_io (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [17:0] tw_i,
    input  logic [5:0]  ss_i,
    // Device strobe from the microcode.
    input  logic        dev_strobe_i,
    input  logic        tick_i,
    input  logic [17:0] ctl_i,          // Spacewar! control boxes (IOT 11)
    input  logic        pen_en_i,       // light pen over the screen
    input  logic [9:0]  pen_x_i,        // pen position, display coordinates 0..1022
    input  logic [9:0]  pen_y_i,
    input  logic        dt_req_i,
    input  logic        drp_sel_i,      // 1 = Type 23 parallel drum on IOT 61-63 (SIMH "set drp enabled")
    input  logic        inst_i,         // one pulse per instruction fetch (drum time base)
    input  logic        drp_go_i,       // the processor is at the event word (EVT)
    output logic        drp_hold_o,     // a drum event is due or a transfer is running
    output logic        io_skip_o,
    output logic        drm_dma_o,
    output logic [15:0] drm_addr_o,
    output logic [17:0] drm_wdata_o,
    output logic        drm_we_o,
    input  logic [17:0] drm_rdata_i,
    output logic [16:0] drm_maddr_o,
    input  logic [17:0] drm_mrdata_i,
    output logic [17:0] drm_mwdata_o,
    output logic        drm_mwe_o,
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,
    input  logic        iot_wait_i,     // IR bit 5 (the IOT's "i" bit)
    output logic        rdr_busy_o,     // reader assembling a frame or word
    output logic        tti_flag_o,     // keyboard character waiting (tyi with wait)
    input  logic [17:0] io_i,
    input  logic [17:0] ac_i,
    output logic [17:0] devdata_o,
    input  logic        kbd_valid_i,
    input  logic [17:0] kbd_data_i,
    output logic        kbd_pop_o,
    input  logic        tape_valid_i,
    input  logic [17:0] tape_data_i,
    output logic        tape_pop_o,
    output logic [17:0] tty_data_o,
    output logic        tty_stb_o,
    output logic [17:0] punch_data_o,
    output logic        punch_stb_o,
    output logic [7:0]  lpt_char_o,
    output logic        lpt_stb_o,
    output logic        lpt_busy_o,
    output logic [9:0]  dpy_x_o,
    output logic [9:0]  dpy_y_o,
    output logic [2:0]  dpy_int_o,
    output logic        dpy_stb_o,
    input  logic [5:0]  flag_set_i,
    input  logic [5:0]  flag_clr_i,
    output logic [5:0]  flag_o,
    input  logic        sbs_set_i,
    input  logic        sbs_clr_i,
    output logic        sbs_enb_o,
    input  logic        sbs_req_i,
    output logic        sbs_pending_o,
    input  logic        sbs_ack_i,
    input  logic        sbs_dbk_i,
    input  logic [3:0]  sbs_dbk_lvl_i,
    input  logic        sbs16_i,        // 1 = 16-channel sequence break (SIMH default), 0 = one channel
    output logic [3:0]  sbs_lvl_o,      // level being entered (block at 4*lvl)
    output logic        sbs_on_o,
    output logic [17:0] status_o
);
  logic [5:0] flag_q;
  always_ff @(posedge clk_i or negedge rst_n_i)
    if (!rst_n_i) flag_q <= 6'd0;
    else flag_q <= (flag_q | flag_set_i) & ~flag_clr_i;
  assign flag_o = flag_q;
  assign drp_hold_o = '0;
  assign io_skip_o = '0;
  assign drm_dma_o = '0;
  assign drm_addr_o = '0;
  assign drm_wdata_o = '0;
  assign drm_we_o = '0;
  assign drm_maddr_o = '0;
  assign drm_mwdata_o = '0;
  assign drm_mwe_o = '0;
  assign rdr_busy_o = '0;
  assign tti_flag_o = '0;
  assign devdata_o = '0;
  assign kbd_pop_o = '0;
  assign tape_pop_o = '0;
  assign tty_data_o = '0;
  assign tty_stb_o = '0;
  assign punch_data_o = '0;
  assign punch_stb_o = '0;
  assign lpt_char_o = '0;
  assign lpt_stb_o = '0;
  assign lpt_busy_o = '0;
  assign dpy_x_o = '0;
  assign dpy_y_o = '0;
  assign dpy_int_o = '0;
  assign dpy_stb_o = '0;
  assign sbs_enb_o = '0;
  assign sbs_pending_o = '0;
  assign sbs_lvl_o = '0;
  assign sbs_on_o = '0;
  assign status_o = '0;
endmodule
