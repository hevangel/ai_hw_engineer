// A clock gate without a latch: the enable is taken at the falling edge, so that the gated
// clock has no short pulse
module k6_clkgate (
    input  logic clk, en,
    output logic gclk
);
    logic on;
    always_ff @(negedge clk) on <= en;
    assign gclk = clk & on;
endmodule
