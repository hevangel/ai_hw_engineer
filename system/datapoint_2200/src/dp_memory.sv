// Main memory: one to four 2K cards (models 2200-102, -104, -106, -108).
module dp_memory #(
    parameter int CARDS = 4
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        phi_out,
    input  logic        phi_in,
    input  logic        clocks_on,   // complement of INH MEMORY
    input  logic [12:6] page,        // P12-P11 select the card, P10-P6 the register
    input  logic        write,
    input  logic        data_in,
    output logic        data_out
);
    logic [3:0] out;

    for (genvar i = 0; i < 4; i++) begin : g_card
        if (i < CARDS) begin : g_fitted
            dp_memory_card u_card (
                .clk, .rst_n, .select(page[12:11] == 2'(i)), .chip(page[10:6]),
                .phi_out(phi_out && clocks_on), .phi_in(phi_in && clocks_on),
                .write, .data_in, .data_out(out[i])
            );
        end else begin : g_empty
            // ASSUMPTION: an empty slot leaves the open-collector MEM OUTPUTS
            // line released, which the processor reads as zero bits.
            assign out[i] = 1'b0;
        end
    end
    assign data_out = |out;
endmodule
