// Common maintenance bus. Words travel as hex strings at the JSON boundary.
input logic clk, rst_n, step, deposit,
/* verilator lint_off UNUSEDSIGNAL */
input logic [15:0] address,
input logic [95:0] data,
output logic [95:0] observed, display,
output logic [15:0] pc,
output logic halted, fault
/* verilator lint_on UNUSEDSIGNAL */
