// A sleep request only follows a write of SLP_EN. The SCI_EN and SMI enable
// invariants are inside the module (`ifdef FORMAL).
module amd645_pm_props (input logic clk);
    (* anyseq *) logic       pm_tick, t32, wr, pwrbtn_n, rtc_irq_n, bm;
    (* anyseq *) logic [7:0] addr, wdata;
    (* anyseq *) logic [9:0] gp;
    logic       rst_n = 1'b0, past = 1'b0;
    logic       sci, smi, sleep_req;
    logic [2:0] sleep_type;
    logic [7:0] rdata;
    amd645_pm dut (.clk, .rst_n, .pm_tick, .timer_32bit(t32), .wr, .addr,
        .wdata, .rdata, .pwrbtn_n, .rtc_irq_n, .bus_master(bm), .gp_event(gp),
        .sci, .smi, .sleep_req, .sleep_type);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        if (past && sleep_req) assert ($past(wr && addr == 8'h05 && wdata[5]));
        cover (past && sci);
        cover (past && smi);
        cover (past && sleep_req);
    end
endmodule
