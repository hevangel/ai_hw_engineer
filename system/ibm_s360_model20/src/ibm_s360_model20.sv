// IBM System/360 Model 20 (2020) — Complete Functional System Top-Level.
//
// Integrates the authentic 16-bit Model 20 CPU (ibm_s360_m20_cpu: R8..R15,
// 32-bit PSW, 16-bit addressing, BAS/BASR, halfword/SI/SS/SVC/IO), 16 KiB
// core storage, integrated 2560 MFCM card reader & 2203 line printer byte
// interfaces, and the 2020 operator control panel (#390).

`ifndef IBM_S360_MODEL20_SV
`define IBM_S360_MODEL20_SV

`timescale 1ns/1ps

module ibm_s360_model20 #(
    parameter int unsigned MEM_BYTES = 16384
) (
    input  logic        clk,
    input  logic        rst_n,

    // 2020 Operator Control Panel
    input  logic        panel_sys_reset_pulse,
    input  logic        panel_start_pulse,
    input  logic        panel_stop_pulse,
    input  logic [15:0] panel_addr,
    input  logic [7:0]  panel_data_in,
    input  logic        panel_store_btn,
    output logic [7:0]  panel_data_out,

    // Status lamps & architectural observability
    output logic        lamp_system,
    output logic        lamp_manual,
    output logic        lamp_wait,
    output logic        lamp_check,
    output logic [31:0] psw,
    output logic [31:0] insn_count,
    output logic [15:0] gpr_r8,
    output logic [15:0] gpr_r9,
    output logic [15:0] gpr_r10,
    output logic [15:0] gpr_r11,
    output logic [15:0] gpr_r12,
    output logic [15:0] gpr_r13,
    output logic [15:0] gpr_r14,
    output logic [15:0] gpr_r15,

    // Integrated IBM 2560 MFCM Card Reader (dev 0x0C) & IBM 2203 Printer (dev 0x0E)
    input  logic        mfcm_online,
    input  logic [7:0]  mfcm_rx_data,
    output logic        mfcm_rd_pulse,
    input  logic        prt2203_online,
    output logic        prt2203_valid,
    output logic [7:0]  prt2203_data
);

  localparam int ADDR_W = $clog2(MEM_BYTES);

  logic cpu_run_q;
  logic wait_state;
  logic prog_check;

  always_ff @(posedge clk) begin
    if (!rst_n || panel_sys_reset_pulse) begin
      cpu_run_q <= 1'b0;
    end else if (panel_stop_pulse) begin
      cpu_run_q <= 1'b0;
    end else if (panel_start_pulse) begin
      cpu_run_q <= 1'b1;
    end
  end

  assign lamp_wait   = cpu_run_q && wait_state && !prog_check;
  assign lamp_system = cpu_run_q && !wait_state && !prog_check;
  assign lamp_manual = !cpu_run_q || prog_check;
  assign lamp_check  = prog_check;

  // 16 KiB byte-addressed core storage (1-cycle synchronous ack)
  logic [7:0] core_mem [0:MEM_BYTES-1];

  logic        mem_req, mem_we, mem_ack;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [15:0] mem_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [7:0]  mem_wdata, mem_rdata;

  logic panel_addr_valid;
  assign panel_addr_valid = ({16'd0, panel_addr} < MEM_BYTES);
  assign panel_data_out   = panel_addr_valid ? core_mem[panel_addr[ADDR_W-1:0]] : 8'h00;

  always_ff @(posedge clk) begin
    mem_ack <= 1'b0;
    if (rst_n && !cpu_run_q && panel_store_btn && panel_addr_valid) begin
      core_mem[panel_addr[ADDR_W-1:0]] <= panel_data_in;
    end else if (rst_n && mem_req) begin
      mem_ack <= 1'b1;
      if (mem_we) core_mem[mem_addr[ADDR_W-1:0]] <= mem_wdata;
      else        mem_rdata                     <= core_mem[mem_addr[ADDR_W-1:0]];
    end
  end

  // Integrated I/O bridge (0x0C = 2560 MFCM reader, 0x0E = 2203 printer)
  logic       io_req, io_we, io_ack, io_busy;
  logic [7:0] io_dev, io_wdata, io_rdata;

  always_ff @(posedge clk) begin
    io_ack        <= 1'b0;
    io_busy       <= 1'b0;
    mfcm_rd_pulse <= 1'b0;
    prt2203_valid <= 1'b0;
    if (!rst_n || panel_sys_reset_pulse) begin
      io_rdata     <= 8'h00;
      prt2203_data <= 8'h00;
    end else if (io_req) begin
      io_ack <= 1'b1;
      if (io_we && io_dev == 8'h0E) begin
        if (prt2203_online) begin
          prt2203_valid <= 1'b1;
          prt2203_data  <= io_wdata;
        end else begin
          io_busy <= 1'b1;
        end
      end else if (!io_we && io_dev == 8'h0C) begin
        if (mfcm_online) begin
          mfcm_rd_pulse <= 1'b1;
          io_rdata      <= mfcm_rx_data;
        end else begin
          io_busy  <= 1'b1;
          io_rdata <= 8'h40;
        end
      end else begin
        io_busy <= 1'b1;
      end
    end
  end

  ibm_s360_m20_cpu #(.MEM_BYTES(MEM_BYTES)) u_m20_cpu (
      .clk        (clk),
      .rst_n      (rst_n),
      .sys_reset  (panel_sys_reset_pulse),
      .run_en     (cpu_run_q),
      .mem_req    (mem_req),
      .mem_we     (mem_we),
      .mem_addr   (mem_addr),
      .mem_wdata  (mem_wdata),
      .mem_rdata  (mem_rdata),
      .mem_ack    (mem_ack),
      .io_req     (io_req),
      .io_we      (io_we),
      .io_dev     (io_dev),
      .io_wdata   (io_wdata),
      .io_rdata   (io_rdata),
      .io_ack     (io_ack),
      .io_busy    (io_busy),
      .psw_out    (psw),
      .wait_state (wait_state),
      .prog_check (prog_check),
      .insn_count (insn_count),
      .gpr_r8     (gpr_r8),
      .gpr_r9     (gpr_r9),
      .gpr_r10    (gpr_r10),
      .gpr_r11    (gpr_r11),
      .gpr_r12    (gpr_r12),
      .gpr_r13    (gpr_r13),
      .gpr_r14    (gpr_r14),
      .gpr_r15    (gpr_r15)
  );

endmodule

`endif
