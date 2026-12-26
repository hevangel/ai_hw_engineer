// Division, square root and remainder, two bits of the result per clock.
module k6_fdiv (
    input  logic        clk,
    input  logic        start,
    input  logic        root,               // square root of a
    input  logic [67:0] a, b,               // significands with the leading one in bit 67
    input  logic        odd,                // root: a has an odd exponent. Else: a is half as much
    input  logic [6:0]  steps,              // bits of the quotient, or root
    output logic        busy,
    output logic [71:0] q,                  // the last bit is the last step
    output logic [72:0] rem                 // like b, with four more bits below
);
    logic [71:0] d;
    logic [72:0] r;
    logic [71:0] rad;                       // bits of the radicand that are not used yet
    logic [6:0]  n;
    logic        first, sq;

    typedef struct packed {
        logic [72:0] r;
        logic [71:0] q, rad;
    } st_t;
    function automatic st_t step(st_t s, logic one, logic sqrt, logic [71:0] by);
        logic [74:0] t, u;
        t = sqrt ? {s.r, s.rad[71:70]} : one ? {2'd0, s.r} : {1'b0, s.r, 1'b0};
        u = t - (sqrt ? {1'b0, s.q, 2'b01} : {3'd0, by});
        step.r   = u[74] ? t[72:0] : u[72:0];
        step.q   = {s.q[70:0], !u[74]};
        step.rad = {s.rad[69:0], 2'b00};
    endfunction
    st_t s0, s1, s2;
    assign s0 = '{r, q, rad};
    assign s1 = step(s0, first, sq, d);
    assign s2 = step(s1, 1'b0, sq, d);
    assign busy = n != 7'd0;
    // A short root leaves bits of the radicand unused. They only have to show that it is not exact
    assign rem  = r | 73'(sq && rad != '0);
    always_ff @(posedge clk) begin
        if (start) begin
            n     <= steps;
            first <= 1'b1;
            sq    <= root;
            d     <= {b, 4'd0};
            q     <= '0;
            r     <= root ? '0 : odd ? {2'd0, a, 3'd0} : {1'b0, a, 4'd0};
            // Two bits in front of the point
            rad   <= odd ? {a, 4'd0} : {1'b0, a, 3'd0};
        end else if (busy) begin
            first <= 1'b0;
            {r, q, rad} <= n == 7'd1 ? s1 : s2;
            n     <= n == 7'd1 ? 7'd0 : n - 7'd2;
        end
    end
endmodule
