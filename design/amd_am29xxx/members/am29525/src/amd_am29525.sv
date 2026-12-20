// amd_am29525.sv — AMD Am29525 dual 8-deep pipeline register wrapper
// Instantiates shared parameterized amd_am29524 with VARIANT_9525 = 1'b1.
// Reference: 1986 Array Processing Handbook p. 134 (Order # 07593A, BD006020).

`default_nettype none

module amd_am29525 (
    input  wire        clk_i,
    input  wire [7:0]  d_i,
    input  wire        i1_i,
    input  wire        i0_i,
    input  wire        s3_i,
    input  wire        s2_i,
    input  wire        s1_i,
    input  wire        s0_i,
    input  wire        oe_i,
    output wire [7:0]  y_o,
    output wire        y_oe_o
`ifdef FORMAL
    ,
    output wire [7:0]  form_a0_o, form_a1_o, form_a2_o, form_a3_o,
    output wire [7:0]  form_a4_o, form_a5_o, form_a6_o, form_a7_o,
    output wire [7:0]  form_b0_o, form_b1_o, form_b2_o, form_b3_o,
    output wire [7:0]  form_b4_o, form_b5_o, form_b6_o, form_b7_o
`endif
);

    amd_am29524 #(
        .VARIANT_9525(1'b1)
    ) u_core (
        .clk_i  (clk_i),
        .d_i    (d_i),
        .i1_i   (i1_i),
        .i0_i   (i0_i),
        .s3_i   (s3_i),
        .s2_i   (s2_i),
        .s1_i   (s1_i),
        .s0_i   (s0_i),
        .oe_i   (oe_i),
        .y_o    (y_o),
        .y_oe_o (y_oe_o)
`ifdef FORMAL
        ,
        .form_a0_o (form_a0_o), .form_a1_o (form_a1_o),
        .form_a2_o (form_a2_o), .form_a3_o (form_a3_o),
        .form_a4_o (form_a4_o), .form_a5_o (form_a5_o),
        .form_a6_o (form_a6_o), .form_a7_o (form_a7_o),
        .form_b0_o (form_b0_o), .form_b1_o (form_b1_o),
        .form_b2_o (form_b2_o), .form_b3_o (form_b3_o),
        .form_b4_o (form_b4_o), .form_b5_o (form_b5_o),
        .form_b6_o (form_b6_o), .form_b7_o (form_b7_o)
`endif
    );

`ifdef FORMAL
`include "amd_am29525_props.sv"
`endif

endmodule

`default_nettype wire
