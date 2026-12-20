// amd_am29527.sv — AMD AM29527 (Sine function generator, low byte)
// Instantiates shared parameterized amd_am29526 #(.IS_COS(1'b0), .IS_LSB(1'b1)).

`default_nettype none

module amd_am29527 (
    input  wire [10:0] a_i,
    input  wire        e1_n_i,
    input  wire        e2_i,
    input  wire        e3_i,
    output wire [7:0]  f_o,
    output wire        f_oe_o
);

    amd_am29526 #(
        .IS_COS (1'b0),
        .IS_LSB (1'b1)
    ) u_rom (
        .a_i    (a_i),
        .e1_n_i (e1_n_i),
        .e2_i   (e2_i),
        .e3_i   (e3_i),
        .f_o    (f_o),
        .f_oe_o (f_oe_o)
    );

endmodule

`default_nettype wire
