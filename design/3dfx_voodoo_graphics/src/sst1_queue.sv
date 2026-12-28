// FIFO entries are complete posted PCI writes. A full queue applies
// backpressure without allowing simultaneous writes to its read slot.
module sst1_queue (
    input logic clk, rst_n, push, pop,
    input logic [23:0] addr,
    input logic [31:0] data,
    input logic [3:0] be,
    output logic [23:0] head_addr,
    output logic [31:0] head_data,
    output logic [3:0] head_be,
    output logic empty, full,
    output logic [5:0] space
);
    logic [59:0] entries [0:63];
    logic [5:0] rd, wr;
    logic [6:0] used;
    assign empty = used == 0;
    assign full = used == 64;
    assign space = empty ? 63 : 6'(7'd64 - used);
    assign {head_addr,head_data,head_be} = entries[rd];
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd <= 0; wr <= 0; used <= 0;
        end else begin
            if (push && !full) begin
                entries[wr] <= {addr,data,be};
                wr <= wr + 1'b1;
            end
            if (pop && !empty) rd <= rd + 1'b1;
            case ({push && !full,pop && !empty})
                2'b10: used <= used + 1'b1;
                2'b01: used <= used - 1'b1;
                default: ;
            endcase
        end
    end
`ifdef FORMAL
    `include "sst1_queue_props.sv"
`endif
endmodule
