// The multiplier of the floating-point unit: the exact product of two numbers.
module k6_fmul
    import k6_pkg::*;
(
    input  fn_t  a, b,
    output fx_t  r,
    output logic z
);
    logic [135:0] p;
    assign p = a.m * b.m;
    assign z = a.z || b.z;
    assign r = '{a.s ^ b.s, a.e + b.e, z ? '0 : {p, 4'd0}, 1'b0};
endmodule
