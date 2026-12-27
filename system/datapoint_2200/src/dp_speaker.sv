// Decoder board speaker circuit (sheet 1): BEEP gates a 1500 Hz tone for about
// 100 ms, CLICK gives a single pulse of it.
module dp_speaker #(
    parameter int CLK_HZ = 4_920_000
) (
    input  logic clk,
    input  logic rst_n,
    input  logic beep,
    input  logic click,
    output logic speaker
);
    localparam int HALF = CLK_HZ / 3000;
    logic [11:0] tone;
    logic [8:0]  halves;       // half periods still to play

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tone    <= 12'd0;
            halves  <= 9'd0;
            speaker <= 1'b0;
        end else begin
            if (beep || click) begin
                halves  <= beep ? 9'd300 : 9'd1;
                tone    <= 12'd0;
                speaker <= 1'b1;
            end else if (halves != 9'd0) begin
                if (tone == 12'(HALF - 1)) begin
                    tone    <= 12'd0;
                    halves  <= halves - 9'd1;
                    speaker <= (halves != 9'd1) && !speaker;
                end else begin
                    tone <= tone + 12'd1;
                end
            end
        end
    end
endmodule
