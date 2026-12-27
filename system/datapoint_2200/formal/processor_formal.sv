// The processor with its scheduler, any memory contents and any console.
module processor_formal (
    input logic clk, rst_n, run_sw, stop, reset_p, eor_reboot, mem_data,
    input logic [7:0] a_in
);
    logic div64, phi_reg, phi_out, phi_in, en_comp, strobe1, strobe2, strobe4, late, int_face_clk;
    logic [3:0] step;
    logic [1:0] phase;
    logic inc_p;
`ifdef COVER_RUN
    // Covers only. Word 0 goes by before RUN can act and would come back 2560
    // clocks later, so P is first counted to 2, as the boot loader counts it.
    // Memory repeats one arbitrary byte.
    (* anyconst *) logic [7:0] code;
    logic [7:0] t = 8'd0;
    always_ff @(posedge clk) t <= (t == 8'hff) ? t : t + 8'd1;
    assign inc_p = (t == 8'd5) || (t == 8'd6);
    always_comb begin
        assume (mem_data == code[step[2:0]]);
        assume (rst_n == (t >= 8'd2));
        assume (run_sw == (t == 8'd8));
        assume (!stop && !reset_p && !eor_reboot && a_in == 8'd0);
    end
`else
    assign inc_p = 1'b0;
`endif
    dp_scheduler u_scheduler (.*);
    dp_processor u_processor (.*, .ext_write(1'b0), .ext_data(1'b0),
        .bus_data(), .address(), .mem_read(), .mem_write(), .mem_clocks(), .mem_word(), .word_select(),
        .a_out(), .ex_strobe(), .input_strobe(), .ex_code(), .halt_line(), .running(), .fetching(),
        .executing(), .instruction_end(), .ir(), .reg_b(), .reg_c(), .reg_d(), .reg_e(), .reg_h(),
        .reg_l(), .flags(), .sp());
endmodule
