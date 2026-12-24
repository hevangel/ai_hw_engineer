// PCI and motherboard interrupt steering (registers 54h-58h): each PIRQx# or
// MIRQx input is routed to one ISA IRQ line. 54h bits 3-0 choose, for
// PIRQA#-PIRQD#, the edge-triggered sense (0, inverted) or level (1).
`default_nettype none
module amd645_irq_route (
    input  wire logic [7:0] r54,
    input  wire logic [7:0] r55,
    input  wire logic [7:0] r56,
    input  wire logic [7:0] r57,
    input  wire logic [7:0] r58,
    input  wire logic [3:0] pirq_n,     // A, B, C, D
    input  wire logic [2:0] mirq,       // 0, 1, 2
    input  wire logic [15:0] isa_irq,
    output logic [15:0]     irq
);
    logic [3:0] sel [7];
    logic [6:0] act;
    // Field order from the VT82C586B data sheet, which states that earlier
    // revisions (and, we infer, AMD 21095B) document these fields wrongly.
    assign sel[0] = r56[7:4];   assign sel[1] = r56[3:0];     // PIRQA#, B#
    assign sel[2] = r57[7:4];   assign sel[3] = r55[7:4];     // PIRQC#, D#
    assign sel[4] = r55[3:0];   assign sel[5] = r57[3:0];     // MIRQ0, 1
    assign sel[6] = r58[3:0];                                 // MIRQ2
    // ASSUMPTION B10: the routed request presented to the 8259 is active
    // high while the PCI line is low, whichever sense 54h selects.
    assign act = {mirq, ~pirq_n};

    always_comb begin
        irq = isa_irq;
        for (int s = 0; s < 7; s++)
            // IRQ 0, 2, 8 and 13 cannot be selected.
            if (act[s] && sel[s] != 4'd0 && sel[s] != 4'd2
                && sel[s] != 4'd8 && sel[s] != 4'd13)
                irq[sel[s]] = 1'b1;
    end
    logic unused;
    assign unused = &{1'b0, r54, r58[7:4]};
endmodule
`default_nettype wire
