`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_eu_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        bus_ready_i,
    input  logic [15:0] bus_rdata_i,
    input  logic        intr_i,
    input  logic [7:0]  intr_vec_i,
    input  logic        intr_cascade_i,
    input  logic        nmi_i,
    input  logic        hlda_i,
    input  logic        test_n_i,
    input  logic        relreg_et_i,
    output logic        bus_req_o,
    output logic        bus_write_o,
    output logic        bus_fetch_o,
    output logic        bus_first_o,
    output logic        bus_io_o,
    output logic        bus_intack_o,
    output logic [19:0] bus_addr_o,
    output logic [1:0]  bus_be_o,
    output logic [15:0] bus_wdata_o,
    output logic        intack_pulse_o,
    output logic        nmi_ack_o,
    output logic        halted_o,
    output logic        fault_o,
    output logic        retire_o,
    output logic        lock_o,
    output logic        redirect_o,
    output logic        prefetch_suspend_o,
    output logic        arbitration_inhibit_o,
    output logic        esc_valid_o,
    output logic [5:0]  esc_opcode_o,
    output logic [19:0] esc_address_o,
    output logic [127:0] regs_o,
    output logic [63:0]  segs_o,
    output logic [15:0]  ip_o,
    output logic [15:0]  flags_o
);
  intel_80186_eu dut (.clk_en(1'b1), .*);
endmodule
