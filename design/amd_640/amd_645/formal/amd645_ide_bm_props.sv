// PRD and buffer addresses stay aligned. Strobe exclusivity and bus ownership
// (multiword), FIFO bounds, Direction and
// stop behaviour are invariants inside the module (`ifdef FORMAL).
module amd645_ide_bm_props (input logic clk);
    (* anyseq *) logic        wr, drive_irq, mem_ack, dmarq, udma, iordy;
    (* anyseq *) logic [1:0]  cycle;
    (* anyseq *) logic [2:0]  addr;
    (* anyseq *) logic [7:0]  wdata;
    (* anyseq *) logic [31:0] mem_rdata;
    logic        rst_n = 1'b0, past = 1'b0;
    logic        irq, mem_req, mem_we, dmack, dior, diow;
    logic [31:0] mem_addr, mem_wdata;
    logic [3:0]  mem_be;
    logic [7:0]  rdata;
    logic [15:0] dd_o;
    amd645_ide_bm dut (.clk, .rst_n, .wr, .addr, .wdata, .rdata, .drive_irq,
        .irq, .mem_req, .mem_we, .mem_addr, .mem_be, .mem_wdata, .mem_ack,
        .mem_rdata, .udma, .cycle, .iordy, .dmarq, .dmack, .dior, .diow, .dd_i(16'h0), .dd_o);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (rst_n) begin
            assert (mem_addr[1:0] == 0);
            assert (mem_be == 4'h3 || mem_be == 4'hC);
        end
        cover (past && dior);
        cover (past && diow);
    end
endmodule
