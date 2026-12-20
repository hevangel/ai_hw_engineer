// Unconstrained stand-in for intel_8008, used only by the "prove" task of
// formal/intel_8008_native.sby. Every output is a free signal each cycle, so
// pin-level properties proven against this stub hold for any core behavior.
// Properties that depend on the real core (marked FORMAL_CORE_STUB in
// intel_8008_native.sv) are checked by the bmc task with the real core.
module intel_8008 (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ready,
    output logic [13:0] mem_addr,
    output logic        mem_read,
    output logic        mem_write,
    input  logic [7:0]  mem_data_i,
    output logic [7:0]  mem_data_o,
    output logic [4:0]  io_port,
    output logic        io_read,
    output logic        io_write,
    input  logic [7:0]  io_data_i,
    output logic [7:0]  io_data_o,
    input  logic        interrupt_i,
    input  logic [7:0]  interrupt_opcode,
    output logic        halted,
    output logic        retire,
    output logic [13:0] pc_debug,
    output logic [7:0]  a_debug,
    output logic [3:0]  flags_debug,
    output logic [1:0]  cyc_type,
    output logic [1:0]  exec_n,
    output logic        next_pci,
    output logic        next_halt
);
    (* anyseq *) logic [13:0] s_mem_addr, s_pc;
    (* anyseq *) logic [7:0]  s_mem_data_o, s_io_data_o, s_a;
    (* anyseq *) logic [4:0]  s_io_port;
    (* anyseq *) logic [3:0]  s_flags;
    (* anyseq *) logic [1:0]  s_cyc, s_exec;
    (* anyseq *) logic [8:0]  s_bits;
    assign mem_addr = s_mem_addr;
    assign pc_debug = s_pc;
    assign mem_data_o = s_mem_data_o;
    assign io_data_o = s_io_data_o;
    assign a_debug = s_a;
    assign io_port = s_io_port;
    assign flags_debug = s_flags;
    assign cyc_type = s_cyc;
    assign exec_n = s_exec;
    assign {mem_read, mem_write, io_read, io_write, halted, retire,
            next_pci, next_halt} = s_bits[7:0];
    // Inputs are deliberately unused.
    logic unused;
    assign unused = ^{clk, rst_n, ready, mem_data_i, io_data_i, interrupt_i,
                      interrupt_opcode, s_bits[8]};
endmodule
