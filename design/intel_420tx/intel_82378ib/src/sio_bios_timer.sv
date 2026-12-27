// 82378IB BIOS timer (data book 4.3.4 and 5.7.2): a 16-bit down counter on
// SYSCLK / 8 that stops at zero. SYSCLK is PCICLK / 4, or / 3 (4Dh bits 2-0).
`default_nettype none
module sio_bios_timer (
    input  wire logic        clk,          // PCICLK
    input  wire logic        rst_n,
    input  wire logic        div3,         // 4Dh bits 2-0 = 001
    input  wire logic [1:0]  we,           // byte lanes of the count
    input  wire logic [15:0] wdata,
    output logic [15:0]      count
);
    logic [4:0] pre;                       // 32 or 24 PCI clocks per count
    logic       tick;
    assign tick = pre >= (div3 ? 5'd23 : 5'd31);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pre <= 5'd0;
            count <= 16'h0;                // ASSUMPTION A6: undefined at reset
        end else begin
            // the divider free runs, so the first interval may be short
            pre <= tick ? 5'd0 : pre + 5'd1;
            if (we != 2'b00) begin
                if (we[0]) count[7:0]  <= wdata[7:0];
                if (we[1]) count[15:8] <= wdata[15:8];
            end else if (tick && count != 16'h0)
                count <= count - 16'd1;
        end
    end
endmodule
`default_nettype wire
