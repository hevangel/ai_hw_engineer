// Keyboard logic (drawing 03-1-01-0021), character register part.
//
// The host supplies the code of the key that was pressed; the original found
// it by scanning the key matrix with a counter. READ READY stays up until the
// character is taken, and a second key replaces an untaken first one.
module dp_keyboard (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       key_strobe,
    input  logic [6:0] key_code,
    input  logic       keyboard_switch,
    input  logic       display_switch,
    input  logic       crt_ready,
    input  logic       taken,
    output logic [7:0] status,
    output logic [7:0] data
);
    logic ready;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ready <= 1'b0;
            data  <= 8'd0;
        end else if (key_strobe) begin
            ready <= 1'b1;
            data  <= {1'b0, key_code};
        end else if (taken) begin
            ready <= 1'b0;
        end
    end

    assign status = {4'd0, display_switch, keyboard_switch, ready, crt_ready};
endmodule
