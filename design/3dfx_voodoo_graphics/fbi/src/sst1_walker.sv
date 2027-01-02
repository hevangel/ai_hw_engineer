// Row-major cursor. Capture the half-open window only on an idle start.
module sst1_walker (
    input  logic clk, rst_n, start, step,
    input  logic [9:0] xmin, xmax, ymin, ymax,
    output logic active, row_end,
    output logic [9:0] x, y
);
    logic [9:0] left, right, bottom;
    assign row_end = x == right;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            active <= 0;
            x <= 0;
            y <= 0;
            left <= 0;
            right <= 0;
            bottom <= 0;
        end else if (!active) begin
            if (start && xmin < xmax && ymin < ymax) begin
                active <= 1;
                x <= xmin;
                y <= ymin;
                left <= xmin;
                right <= xmax - 1'b1;
                bottom <= ymax - 1'b1;
            end
        end else if (step) begin
            if (!row_end)
                x <= x + 1'b1;
            else if (y != bottom) begin
                x <= left;
                y <= y + 1'b1;
            end else
                active <= 0;
        end
    end

`ifdef FORMAL
    `include "sst1_walker_props.sv"
`endif
endmodule
