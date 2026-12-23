// The processor with its scheduler, any memory contents and any console.
module processor_formal (
    input logic clk, rst_n, run_sw, stop, reset_p, eor_reboot, mem_data,
    input logic [7:0] a_in
);
    logic div64, phi_reg, phi_out, phi_in, en_comp, strobe1, strobe2, strobe4, late, int_face_clk;
    logic [3:0] step;
    logic [1:0] phase;
    dp_scheduler u_scheduler (.*);
    dp_processor u_processor (.*, .inc_p(1'b0), .ext_write(1'b0), .ext_data(1'b0),
        .bus_data(), .address(), .mem_read(), .mem_write(), .mem_clocks(), .mem_word(), .word_select(),
        .a_out(), .ex_strobe(), .input_strobe(), .ex_code(), .halt_line(), .running(), .fetching(),
        .executing(), .instruction_end(), .ir(), .reg_b(), .reg_c(), .reg_d(), .reg_e(), .reg_h(),
        .reg_l(), .flags(), .sp());
endmodule
