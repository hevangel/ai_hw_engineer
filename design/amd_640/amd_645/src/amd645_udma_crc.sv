// Ultra DMA CRC: x^16 + x^12 + x^5 + 1, seeded with 4ABAh, one 16-bit data
// word per enable. Polynomial and seed are from ATA/ATAPI-4 (the AMD data
// sheet only names the CRC). ASSUMPTION B9.
`default_nettype none
module amd645_udma_crc (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        init,
    input  wire logic        en,
    input  wire logic [15:0] data,
    output logic [15:0]      crc
);
    function automatic logic [15:0] step(input logic [15:0] c, input logic [15:0] d);
        logic fb;
        step = c;
        for (int i = 15; i >= 0; i--) begin
            fb = step[15] ^ d[i];
            step = {step[14:0], 1'b0};
            if (fb) step ^= 16'h1021;
        end
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n || init) crc <= 16'h4ABA;
        else if (en) crc <= step(crc, data);
    end
endmodule
`default_nettype wire
