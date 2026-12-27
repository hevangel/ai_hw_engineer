// Processor board (drawing 03-1-01-0019), serial arithmetic unit, accumulator
// and flags. The accumulator (two 7495s) shifts right, bit 0 first.
module dp_alu (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       data,          // operand bus, bit 0 first
    input  logic       bit_clk,       // register bit clock (steps 1-8)
    input  logic       div64,
    input  logic       acquire,       // decode window at the end of the fetch word
    input  logic       execute,       // MEM RW: execution word
    input  logic       strobe2,
    input  logic       strobe4,
    input  logic       parallel_load, // INPUT: end of the interface strobe
    input  logic [7:0] parallel_in,
    input  logic [2:0] op,
    input  logic       alu,
    input  logic       shift,
    input  logic       shift_right,
    input  logic       load,          // 3ds or 0d6
    input  logic       a_select,      // A is source or destination
    output logic [7:0] a,
    output logic       carry,
    output logic       zero,
    output logic       sign,
    output logic       parity         // set for an odd number of ones
);
    logic addition, subtraction, sum, carry_out, result, a_in, a_clk, last;

    assign addition    = (op == 3'd0) || (op == 3'd1) || (op == 3'd5);  // AD AC XR
    assign subtraction = (op == 3'd2) || (op == 3'd3) || (op == 3'd7);  // SU SB CP
    assign sum         = a[0] ^ data ^ carry;
    assign carry_out   = addition    ? ((a[0] && data) || (carry && (a[0] || data)))
                       : subtraction ? ((!a[0] && data) || (carry && (!a[0] || data)))
                       : 1'b0;
    assign result      = (addition || subtraction) ? sum
                       : (op == 3'd4) ? (a[0] && data) : (a[0] || data);

    // Compare puts A back; anything but arithmetic takes the bus.
    assign a_in  = !alu ? data : (op == 3'd7) ? a[0] : result;
    // Right shift: one clock in the fetch word. Left shift: seven right
    // rotations in the execution word (steps 1-7).
    assign last  = shift_right && acquire && strobe4;
    assign a_clk = (execute && bit_clk && (alu || (load && a_select)))
                 || (execute && bit_clk && shift && !shift_right && !div64)
                 || last;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            a      <= 8'd0;
            carry  <= 1'b0;
            zero   <= 1'b0;
            sign   <= 1'b0;
            parity <= 1'b0;
        end else begin
            if (parallel_load) a <= parallel_in;
            else if (a_clk)    a <= {a_in, a[7:1]};

            if (acquire && shift && strobe4) carry <= shift_right ? a[0] : a[7];
            else if (alu && acquire && !(op == 3'd1 || op == 3'd3)) carry <= 1'b0;
            else if (alu && op == 3'd5) carry <= 1'b0;
            else if (alu && execute && bit_clk) carry <= carry_out;

            if (alu && acquire) begin
                parity <= 1'b0;
                if (strobe2) zero <= 1'b1;
            end else if (alu && execute && bit_clk) begin
                parity <= parity ^ result;
                sign   <= result;
                if (result) zero <= 1'b0;
            end
        end
    end
endmodule
