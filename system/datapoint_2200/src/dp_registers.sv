// Processor board (drawing 03-1-01-0019), registers B, C, D, E, H and L: six
// 74164 shift registers. A selected register always shifts eight places, so a
// source recirculates through the operand bus.
module dp_registers (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       bit_clk,       // register bit clock in an execution word
    input  logic       data,
    input  logic [7:0] rd,            // bits 1-6 = B C D E H L
    input  logic [7:0] wr,
    output logic       bus,           // wired-OR of the selected source
    output logic [7:0] b,
    output logic [7:0] c,
    output logic [7:0] d,
    output logic [7:0] e,
    output logic [7:0] h,
    output logic [7:0] l
);
    logic [7:0] r [1:6];

    always_comb begin
        bus = 1'b0;
        for (int i = 1; i <= 6; i++) bus |= rd[i] && r[i][0];
    end

    always_ff @(posedge clk) begin
        for (int i = 1; i <= 6; i++) begin
            if (!rst_n) r[i] <= 8'd0;
            else if (bit_clk && (rd[i] || wr[i])) r[i] <= {data, r[i][7:1]};
        end
    end

    assign b = r[1];
    assign c = r[2];
    assign d = r[3];
    assign e = r[4];
    assign h = r[5];
    assign l = r[6];

    logic unused;
    assign unused = &{1'b0, rd[7], rd[0], wr[7], wr[0]};
endmodule
