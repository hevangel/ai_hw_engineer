// The BIOS timer only counts down, by one, and stays at zero.
module sio_bios_timer_props (input logic clk);
    (* anyseq *) logic        div3;
    (* anyseq *) logic [1:0]  we;
    (* anyseq *) logic [15:0] wdata;
    logic        rst_n = 1'b0, past = 1'b0;
    logic [15:0] count;
    sio_bios_timer dut (.clk, .rst_n, .div3, .we, .wdata, .count);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (past && $past(we) == 2'b00) begin
            assert (count == $past(count) || count == $past(count) - 16'd1);
            if ($past(count) == 16'd0) assert (count == 16'd0);
        end
        if (past && $past(we) == 2'b11) assert (count == $past(wdata));
        cover (past && $past(we) == 2'b00 && count == 16'd0 && $past(count) == 16'd1);
    end
endmodule
