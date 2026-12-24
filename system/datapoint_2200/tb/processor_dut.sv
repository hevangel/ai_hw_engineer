// Scheduler, processor and memory alone, for lockstep against the board netlist.
module processor_dut #(
    parameter int CARDS = 4
) (
    input  logic        clk, rst_n, run_sw, stop, reset_p, inc_p, eor_reboot, ext_write, ext_data,
    input  logic [7:0]  a_in,
    output logic [3:0]  step,
    output logic [1:0]  phase,
    output logic [12:0] address,
    output logic [7:0]  a_out, ir, reg_b, reg_c, reg_d, reg_e, reg_h, reg_l,
    output logic [3:0]  flags, sp,
    output logic        running, fetching, executing, word_select, mem_clocks, mem_read, mem_write,
    output logic        bus_data, ex_strobe, input_strobe, instruction_end,
    output logic [4:0]  ex_code,
    output logic [5:0]  mem_word
);
    logic div64, phi_reg, phi_out, phi_in, en_comp, strobe1, strobe2, strobe4, late, int_face_clk, mem_data, halt_line;
    dp_scheduler u_scheduler (.*);
    dp_processor u_processor (.*);
    dp_memory #(.CARDS(CARDS)) u_memory (
        .clk, .rst_n, .phi_out, .phi_in, .clocks_on(mem_clocks), .page(address[12:6]),
        .write(mem_write), .data_in(bus_data), .data_out(mem_data));
    logic unused;
    assign unused = ^{int_face_clk, halt_line};
endmodule
