// The adder of the floating-point unit: aligns the smaller number and adds. The sum
// is exact, but for bits so far below that only `st` tells of them.
module k6_fadd
    import k6_pkg::*;
(
    input  fn_t        a, b,
    input  logic       sub,                 // a - b
    input  logic [1:0] rc,                  // an exact zero is negative if rounding goes down
    output fx_t        r,
    output logic       z                    // the sum is zero
);
    fn_t          more, less;
    logic         swap, minus, bs, lost;
    logic [17:0]  d;
    logic [138:0] wide;
    logic [139:0] l, v;
    logic [140:0] sum;
    always_comb begin
        bs    = b.s ^ sub;
        swap  = a.z || (!b.z && (b.e > a.e || (b.e == a.e && b.m > a.m)));
        more   = swap ? b : a;
        less = swap ? a : b;
        minus = a.s ^ bs;
        d     = more.e - less.e;
        l     = {1'b0, more.z ? 68'd0 : more.m, 71'd0};
        wide  = {less.m, 71'd0};
        if (less.z || d > 18'd138) begin
            v    = '0;
            lost = !less.z;
        end else begin
            v    = {1'b0, wide >> d[7:0]};                          // its leading one is still there
            lost = 1'b0;
        end
        sum = minus ? {1'b0, l} - {1'b0, v} - 141'(lost) : {1'b0, l} + {1'b0, v};
        z   = sum == '0 && !lost;
        r   = '{z ? (a.s == bs ? a.s : rc == 2'd1) : swap ? bs : a.s, more.e, sum[139:0], lost};
    end
endmodule
