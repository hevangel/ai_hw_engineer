// The floating-point unit alone, with its state visible to the bench.
module tb_fpu
    import k6_pkg::*;
(
    input  logic        clk, rst_n, in_v, la_v, sd_pop, kill, sr_we,
    input  logic [37:0] in_op,
    input  logic [63:0] in_data,
    input  logic [31:0] in_ip, la, sa, sr_wdata,
    input  logic [10:0] in_fop,
    input  logic [15:0] la_sel, sa_sel, cs,
    input  logic [2:0]  commit_n, sr_num,
    output logic        ready, sd_v, sd_none, busy, idle, es, unmasked,
    output logic [63:0] sd,
    output logic [15:0] sw, cw,
    output logic [31:0] sr_rdata,
    output logic [79:0] r [8],                  // physical registers
    output logic [7:0]  emp
);
    // No MMX instructions here
    logic [7:0][63:0] mm_rf;
    logic [3:0]       mm_we;
    logic [3:0][2:0]  mm_wa;
    logic [3:0][63:0] mm_wd;
    logic             mm_touch;
    assign {mm_we, mm_wa, mm_wd, mm_touch} = '0;
    k6_fpu dut (.*);
    for (genvar i = 0; i < 8; i++) assign r[i] = dut.rf[i];
    assign emp = dut.st.emp;
endmodule
