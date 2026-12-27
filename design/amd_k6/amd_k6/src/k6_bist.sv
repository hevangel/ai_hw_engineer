// Built-in self-test of the K6 (DS 11.1). After RESET it runs March C- over the arrays of the
// caches and the TLBs, one array after the other, twice: with all zeros and with a checkerboard
// as background. The core is held in reset meanwhile, so that no array says it holds anything.
// Then it waits until the time that AMD gives has passed.
// ASSUMPTION A111: the valid, state and replacement bits are not tested
// ASSUMPTION A115: meanwhile the pins behave as in Halt, and requests are taken afterwards
module k6_bist
    import k6_pkg::*;
#(
    parameter int CLOCKS = 295000               // DS 11.1
) (
    input  logic       clk, rst_n,              // rst_n: low while RESET is high
    input  logic       off,                     // for tests of the core: none
    output bist_t      t,
    input  logic [6:0] bad,                     // the array under test has a wrong bit
    output logic       done,
    output logic [6:0] result                   // EAX after RESET: 0 if all arrays are good
);
    // ASSUMPTION A113: the algorithm and the order of the arrays. Sizes in addresses: code cache data,
    // tags, predecode; data cache data, tags; code TLB; data TLB
    function automatic logic [9:0] last(logic [2:0] a);
        case (a)
            3'd0, 3'd2, 3'd3: return 10'd1023;
            3'd1, 3'd4:       return 10'd511;
            3'd5:             return 10'd63;
            default:          return 10'd127;
        endcase
    endfunction

    logic [2:0] array, element;                 // element of March C-: w0; r0w1; r1w0; down r0w1; down r1w0; r0
    logic [9:0] a;
    logic       bg, marching, down, ends;
    logic [18:0] n;                             // clocks since RESET
    assign down = element == 3'd3 || element == 3'd4;
    assign ends = a == (down ? 10'd0 : last(array));
    always_comb begin
        t     = '0;
        t.a   = a;
        t.bg  = bg;
        t.old = element == 3'd2 || element == 3'd4;
        t.nw  = element == 3'd1 || element == 3'd3;
        if (marching) begin
            t.sel[array] = 1'b1;
            t.we = element != 3'd5;
        end
    end
    assign done = off || (!marching && n >= 19'(CLOCKS - 1));

    always_ff @(posedge clk) begin
        if (!done) n <= n + 19'd1;
        if (marching) begin
            // ASSUMPTION A112: one bit of EAX for each array
            if (element != 3'd0 && bad[array]) result[array] <= 1'b1;
            if (!ends) a <= down ? a - 10'd1 : a + 10'd1;
            else begin
                element <= element + 3'd1;
                a <= element == 3'd2 || element == 3'd3 ? last(array) : 10'd0;
                if (element == 3'd5) begin
                    element <= 3'd0;
                    bg <= !bg;
                    if (bg) begin
                        array <= array + 3'd1;
                        if (array == 3'd6) marching <= 1'b0;
                    end
                end
            end
        end
        if (!rst_n) begin
            marching <= 1'b1;
            {array, element, a, bg, n, result} <= '0;
        end
        if (off) begin
            marching <= 1'b0;
            result <= '0;
        end
    end
endmodule
