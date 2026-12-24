// Bank holding a DRAM address: registers 5Ah-5Fh are the ending addresses
// (HA29-22) and 59h bits 2-0 name the last populated bank.
`default_nettype none
module amd640_bank (
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic [29:22]  addr,
    output logic               hit,
    output logic [2:0]         bank
);
    logic [2:0] last;
    assign last = (cfg[8*'h59 +: 3] > 3'd5) ? 3'd5 : cfg[8*'h59 +: 3];
    always_comb begin
        hit  = 1'b0;
        bank = 3'd0;
        for (int i = 5; i >= 0; i--)
            if (3'(i) <= last && addr < cfg[8*('h5A + i) +: 8]) begin
                hit  = 1'b1;
                bank = 3'(i);
            end
    end
endmodule
`default_nettype wire
