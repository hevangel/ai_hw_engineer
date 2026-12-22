module counter(input clk);
  reg [3:0] count = 0;
  reg past_valid = 0;
  always @(posedge clk) begin
    past_valid <= 1;
    count <= count + 1'b1;
    if (past_valid) assert(count == $past(count) + 4'd1);
    cover(count == 3);
  end
endmodule
