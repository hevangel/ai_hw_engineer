// Clock ratio control (AMD 19751C section 3, CLKMUL).
//
// The phase-locked loop itself is analogue and stays outside: it supplies
// core_clk at four (CLKMUL low) or three (CLKMUL high) times CLK, with every
// fourth or third rising edge aligned to a rising edge of CLK. This block
// finds that phase after RESET and marks the core clock whose closing edge is
// the CLK edge. Only the pin side acts on bus_en; everything else runs at the
// core rate.
module amd_am5x86_clock (
    input  logic clk,          // CLK pin
    input  logic core_clk,
    input  logic rst_n,        // RESET pin, inverted
    input  logic tripled,
    output logic core_rst_n,
    output logic bus_en
);
    logic running;
    logic [1:0] phase;

    always_ff @(posedge clk)
        core_rst_n <= rst_n;

    // The first core edge that sees core_rst_n high is one core clock after
    // the CLK edge that released it.
    always_ff @(posedge core_clk) begin
        if (!core_rst_n) begin
            running <= 1'b0;
            phase <= 2'd0;
        end else if (!running) begin
            running <= 1'b1;
            phase <= 2'd1;
        end else begin
            phase <= bus_en ? 2'd0 : phase + 2'd1;
        end
    end
    assign bus_en = running && phase == (tripled ? 2'd2 : 2'd3);
endmodule
