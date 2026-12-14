// Intel 241430-004 ch. 25, INT/INTO REAL-ADDRESS-MODE PROC.
module p5_int_props (
    input logic clk, rst_n, advance,
    input logic [7:0] vector,
    input logic [127:0] gpr,
    input logic [15:0] ss, cs, flags, sequential, data_in
);
    logic last, write;
    logic [31:0] address;
    logic [15:0] data_out, target_ip, target_cs;
    logic [127:0] next_gpr;
    p5_stack_sequence dut (.ss_base({12'b0,ss,4'b0}), .op(8'hcd), .ea(32'b0), .*);

    logic started = 0;
    logic [4:0] phase;
    logic [15:0] captured_ip;
    logic [15:0] frame;
    assign frame = gpr[79:64] - 16'd6;

    always_ff @(posedge clk) begin
        started <= 1;
        if (!rst_n) phase <= 5'b00001;
        else if (advance) begin
            phase <= {phase[3:0],phase[4]};
            if (phase[3]) captured_ip <= data_in;
        end
    end
    always_comb begin
        if (!started) assume (!rst_n);
        else begin
            assert (last == phase[4]);
            assert (write == (|phase[2:0]));
            if (phase[0]) begin
                assert (address == {12'b0,ss,4'b0} + {16'b0,frame + 16'd4});
                assert (data_out == flags);
            end
            if (phase[1]) begin
                assert (address == {12'b0,ss,4'b0} + {16'b0,frame + 16'd2});
                assert (data_out == cs);
            end
            if (phase[2]) begin
                assert (address == {12'b0,ss,4'b0} + {16'b0,frame});
                assert (data_out == sequential);
            end
            if (phase[3]) assert (address == vector * 4);
            if (last) begin
                assert (address == vector * 4 + 2);
                assert (target_ip == captured_ip && target_cs == data_in);
                assert (next_gpr == {gpr[127:80],frame,gpr[63:0]});
            end
        end
    end
endmodule
