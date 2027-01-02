`timescale 1ns/1ps
// Intel 8085 Native Multiplexed-Bus Chip Top (40-pin digital interface).
// Single-clock synchronous RTL clocked by x1_i:
//   - CLK OUT = X1 / 2 (clk_en pulses on falling CLK OUT T-state edges)
//   - RESET IN# synchronized to internal rst_n and RESET OUT
//   - T1: ALE=1, AD=A7:0, A_HI=A15:8
//   - T2: RD#/WR#/INTA# asserted, AD=wdata on writes
//   - TW: holds while READY=0
//   - T3: completes transaction and hands data to core
module intel_8085_chip (
    input  logic        x1_i,
    input  logic        reset_in_n_i,
    input  logic        ready_i,
    input  logic        hold_i,
    input  logic        trap_i,
    input  logic        rst75_i,
    input  logic        rst65_i,
    input  logic        rst55_i,
    input  logic        intr_i,
    input  logic        sid_i,
    input  logic [7:0]  ad_i,
    output logic        clk_out_o,
    output logic        reset_out_o,
    output logic [7:0]  ad_o,
    output logic        ad_oe_o,
    output logic [7:0]  a_hi_o,
    output logic        a_hi_oe_o,
    output logic        ale_o,
    output logic        rd_n_o,
    output logic        rd_oe_o,
    output logic        wr_n_o,
    output logic        wr_oe_o,
    output logic        io_m_o,
    output logic        io_m_oe_o,
    output logic [1:0]  s_o,
    output logic        s_oe_o,
    output logic        inta_n_o,
    output logic        hlda_o,
    output logic        sod_o,
    // Observability
    output logic        inte_o,
    output logic        halted_o,
    output logic        retire_o,
    output logic        fault_o,
    output logic [15:0] pc_o,
    output logic [15:0] sp_o,
    output logic [55:0] regs_o,
    output logic [7:0]  flags_o,
    output logic [2:0]  mask_o,
    output logic [2:0]  pend_o,
    output logic [1:0]  tstate_o
);
  typedef enum logic [1:0] { T_IDLE, T1, T2, T3 } tstate_t;
  tstate_t tstate;

  logic clk_out_q, rst_n_q, clk_en, rst_n;
  logic [1:0] rst_cnt;

  logic        core_req, core_write, core_io, core_intack, core_fetch, core_ready;
  logic [15:0] core_addr;
  logic [7:0]  core_wdata, core_rdata;
  logic        core_hlda;

  logic [15:0] lat_addr;
  logic [7:0]  lat_wdata;
  logic        lat_write, lat_io, lat_intack, lat_fetch;
  logic        bus_owned;

  assign clk_out_o   = clk_out_q;
  assign clk_en      = reset_in_n_i && clk_out_q;
  assign rst_n       = rst_n_q && reset_in_n_i;
  assign reset_out_o = !rst_n;
  assign hlda_o      = core_hlda;
  assign tstate_o    = tstate;
  assign bus_owned   = rst_n && !core_hlda;

  assign core_ready  = (tstate == T3) && ready_i;
  assign core_rdata  = ad_i;

  intel_8085 core (
      .clk          (x1_i),
      .rst_n        (rst_n),
      .clk_en       (clk_en),
      .bus_ready_i  (core_ready),
      .bus_rdata_i  (core_rdata),
      .trap_i       (trap_i),
      .rst75_i      (rst75_i),
      .rst65_i      (rst65_i),
      .rst55_i      (rst55_i),
      .intr_i       (intr_i),
      .hold_i       (hold_i),
      .sid_i        (sid_i),
      .sod_o        (sod_o),
      .bus_req_o    (core_req),
      .bus_write_o  (core_write),
      .bus_io_o     (core_io),
      .bus_intack_o (core_intack),
      .bus_fetch_o  (core_fetch),
      .bus_addr_o   (core_addr),
      .bus_wdata_o  (core_wdata),
      .inte_o       (inte_o),
      .hlda_o       (core_hlda),
      .halted_o     (halted_o),
      .retire_o     (retire_o),
      .fault_o      (fault_o),
      .pc_o         (pc_o),
      .sp_o         (sp_o),
      .regs_o       (regs_o),
      .flags_o      (flags_o),
      .mask_o       (mask_o),
      .pend_o       (pend_o)
  );

  // Pin mux & output enables
  assign ad_o      = (tstate == T1) ? lat_addr[7:0] : lat_wdata;
  assign ad_oe_o   = bus_owned && ((tstate == T1) || ((tstate == T2 || tstate == T3) && lat_write));
  assign a_hi_o    = lat_addr[15:8];
  assign a_hi_oe_o = bus_owned && (tstate != T_IDLE);
  assign ale_o     = bus_owned && (tstate == T1) && !clk_out_q;
  assign rd_n_o    = !(bus_owned && (tstate == T2 || tstate == T3) && !lat_write && !lat_intack);
  assign rd_oe_o   = bus_owned;
  assign wr_n_o    = !(bus_owned && (tstate == T2 || tstate == T3) &&  lat_write && !lat_intack);
  assign wr_oe_o   = bus_owned;
  assign inta_n_o  = !(bus_owned && (tstate == T2 || tstate == T3) &&  lat_intack);
  assign io_m_o    = lat_io;
  assign io_m_oe_o = bus_owned;
  assign s_oe_o    = bus_owned;

  always_comb begin
    if (halted_o && tstate == T_IDLE) s_o = 2'b00; // Halt
    else if (tstate == T_IDLE)        s_o = 2'b00;
    else if (lat_write)               s_o = 2'b01; // Write
    else if (lat_fetch)               s_o = 2'b11; // Opcode fetch
    else                              s_o = 2'b10; // Read
  end

  always_ff @(posedge x1_i) begin
    if (!reset_in_n_i) begin
      clk_out_q  <= 1'b0;
      rst_n_q    <= 1'b0;
      rst_cnt    <= 2'd2;
      tstate     <= T_IDLE;
      lat_addr   <= 16'h0000;
      lat_wdata  <= 8'h00;
      lat_write  <= 1'b0;
      lat_io     <= 1'b0;
      lat_intack <= 1'b0;
      lat_fetch  <= 1'b0;
    end else begin
      clk_out_q <= ~clk_out_q;
      if (clk_out_q) begin
        if (!rst_n_q) begin
          if (rst_cnt != 2'd0) rst_cnt <= rst_cnt - 2'd1;
          else rst_n_q <= 1'b1;
        end else begin
          case (tstate)
            T_IDLE: begin
              if (core_req && !core_hlda) begin
                lat_addr   <= core_addr;
                lat_wdata  <= core_wdata;
                lat_write  <= core_write;
                lat_io     <= core_io;
                lat_intack <= core_intack;
                lat_fetch  <= core_fetch;
                tstate     <= T1;
              end
            end
            T1: tstate <= T2;
            T2: tstate <= T3;
            T3: begin
              if (ready_i) begin
                tstate <= T_IDLE;
              end
            end
            default: tstate <= T_IDLE;
          endcase
        end
      end
    end
  end

`ifdef FORMAL
  `include "intel_8085_chip_props.sv"
`endif
endmodule
