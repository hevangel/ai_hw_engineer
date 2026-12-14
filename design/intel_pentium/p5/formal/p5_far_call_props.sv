// Intel 241430-004 ch. 25, CALL ptr16:16 in real mode.
module p5_far_call_props (
    input logic clk, rst_n, advance,
    input logic [127:0] gpr,
    input logic [15:0] ss, cs, sequential,
    input logic [31:0] ea
);
    logic last, write;
    logic [31:0] address;
    logic [15:0] data_out, target_ip, target_cs;
    logic [127:0] next_gpr;
    p5_stack_sequence dut (.ss_base({12'b0,ss,4'b0}), .op(8'h9a), .vector(8'b0), .flags(16'b0), .data_in(16'b0), .*);

    logic started = 0;
    logic ip_phase;
    logic [15:0] frame;
    assign frame = gpr[79:64] - 16'd4;
    always_ff @(posedge clk) begin
        started <= 1;
        if (!rst_n) ip_phase <= 0;
        else if (advance) ip_phase <= !ip_phase;
    end
    always_comb begin
        if (!started) assume (!rst_n);
        else begin
            assert (write && last == ip_phase);
            assert (data_out == (ip_phase ? sequential : cs));
            assert (address == {12'b0,ss,4'b0} +
                    {16'b0,ip_phase ? frame : frame + 16'd2});
            assert ({target_cs,target_ip} == ea);
            assert (next_gpr == {gpr[127:80],frame,gpr[63:0]});
        end
    end
endmodule
