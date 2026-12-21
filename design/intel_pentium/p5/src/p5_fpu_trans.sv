// Transcendental and remainder instructions for p5_fpu (placeholder until
// the double-precision function unit lands; p5_fpu reports these opcodes
// as unsupported while p5_fpu_pkg::TRANS_IMPLEMENTED is 0).
/* verilator lint_off UNUSEDSIGNAL */
module p5_fpu_trans (
    input  logic clk, rst_n,
    input  logic go,
    input  logic [3:0] op,
    input  logic [1:0] rc,
    input  logic [79:0] a, b,
    output logic done,
    output logic [79:0] r0, r1,
    output logic [15:0] cc, ccmask,
    output logic [1:0] kind,
    output logic nores
);
    always_ff @(posedge clk) done <= rst_n && go;
    assign r0 = a;
    assign r1 = b;
    assign cc = 0;
    assign ccmask = 0;
    assign kind = 0;
    assign nores = 1;
endmodule
/* verilator lint_on UNUSEDSIGNAL */
