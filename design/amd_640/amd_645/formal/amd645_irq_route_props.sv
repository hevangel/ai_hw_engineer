// Steering never drives IRQ 0, 2, 8 or 13 and never removes an ISA request;
// with every input idle the lines equal the ISA requests.
module amd645_irq_route_props (input logic clk);
    (* anyseq *) logic [7:0]  r54, r55, r56, r57, r58;
    (* anyseq *) logic [3:0]  pirq_n;
    (* anyseq *) logic [2:0]  mirq;
    (* anyseq *) logic [15:0] isa;
    logic [15:0] irq;
    amd645_irq_route dut (.r54, .r55, .r56, .r57, .r58, .pirq_n, .mirq,
        .isa_irq(isa), .irq);
    always @(posedge clk) begin
        assert ((irq & 16'h2105) == (isa & 16'h2105));
        assert ((irq & isa) == isa);
        if (pirq_n == 4'hF && mirq == 0) assert (irq == isa);
        if (!pirq_n[0] && r56[3:0] == 4'd10) assert (irq[10]);
        cover (irq[15] && !isa[15]);
    end
endmodule
