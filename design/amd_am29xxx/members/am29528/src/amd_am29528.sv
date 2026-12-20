// amd_am29528.sv — AMD AM29528 (Cosine function generator, high byte)
// Instantiates shared parameterized amd_am29526 #(.IS_COS(1'b1), .IS_LSB(1'b0)).

`default_nettype none

module amd_am29528 (
    input  wire [10:0] a_i,
    input  wire        e1_n_i,
    input  wire        e2_i,
    input  wire        e3_i,
    output wire [7:0]  f_o,
    output wire        f_oe_o
);

    amd_am29526 #(
        .IS_COS (1'b1),
        .IS_LSB (1'b0)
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
