// 2K memory card (drawing 03-1-01-0020): 32 Intel 1405 512-bit recirculating
// shift registers, 64 words of eight bits in each.
//
// All 32 registers move together, so instead of shifting 16384 flip-flops the
// card keeps the bits still and moves one common position. What the processor
// can observe is the same: one bit per shift clock at the output, a write only
// into the bit now passing the input, and no access to any other word.
// Contents are lost with power on the original; here they start at zero.
module dp_memory_card (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       select,       // PAGE SELECT for this slot
    input  logic [4:0] chip,         // P10-P6
    input  logic       phi_out,      // output clock
    input  logic       phi_in,       // input clock
    input  logic       write,        // WRITE / RECIRCULATE
    input  logic       data_in,
    output logic       data_out
);
    logic        cells [16384] /* verilator public_flat_rw */;
    logic [8:0]  position;           // bit now at the outputs of all registers
    logic [13:0] cell_address;

`ifndef SYNTHESIS
    initial for (int i = 0; i < 16384; i++) cells[i] = 1'b0;
`endif

    // Position 511 at reset: the first output clock brings out bit 0 of the
    // word the processor's position counter calls 0.
    always_ff @(posedge clk) begin
        if (!rst_n)       position <= 9'd511;
        else if (phi_out) position <= position + 9'd1;
    end

    assign cell_address = {chip, position};
    always_ff @(posedge clk) if (phi_in && select && write) cells[cell_address] <= data_in;
    assign data_out = select && cells[cell_address];
endmodule
