// MCM/70 memory and ROM banking. Source: spec/spec.md "Memory map".
//
// 14-bit address space of the 8008:
//   0000-17FF  6 KiB fixed ROM (ROM6k)
//   1800-1FFF  2 KiB banked ROM window; the bank comes from OUT 8, A[7:4]
//   2000-3FFF  RAM (8 KiB in the reconstructed machine)
//
// The ROM contents come from the git-ignored `media/` folder
// (scripts/fetch_media.sh stages the MCM70E package files). The bank register
// is part of the machine, not the CPU, so it lives here.
module mcm70_memory #(
    parameter [8*256-1:0] ROM6K_PATH = "media/ROM6k.hex",
    parameter [8*256-1:0] ROMBANK_PATH = "media/ROMs0-C.hex"
) (
    input  logic        clk,
    input  logic        rst_n,
    // CPU side
    input  logic [13:0] addr,
    input  logic        mem_write,
    input  logic [7:0]  data_in,
    output logic [7:0]  data_out,
    // Board side
    input  logic        bank_write,   // OUT 8 commit
    input  logic [3:0]  bank_value,   // A[7:4] on OUT 8
    output logic [3:0]  bank,
    // Host side (image loading and debug)
    input  logic        host_write,
    input  logic [13:0] host_addr,
    input  logic [7:0]  host_data,
    output logic [7:0]  host_read,
    output logic [1775:0] display_col
);
    logic [7:0] rom6k [0:6143];
    logic [7:0] rombank [0:32767];
    logic [7:0] ram [0:8191];
    logic [3:0] bank_r;
    integer i;

    assign bank = bank_r;

    initial begin
        for (i = 0; i < 8192; i = i + 1) ram[i] = 8'd0;
        $readmemh(ROM6K_PATH, rom6k);
        $readmemh(ROMBANK_PATH, rombank);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) bank_r <= 4'd0;
        else if (bank_write) bank_r <= bank_value;
        if (mem_write && addr >= 14'h2000) ram[addr[12:0]] <= data_in;
        if (host_write) begin
            if (host_addr >= 14'h2000) ram[host_addr[12:0]] <= host_data;
        end
    end

    logic [7:0] mem_value;
    always_comb begin
        if (addr < 14'h1800) mem_value = rom6k[addr[12:0]];
        else if (addr < 14'h2000) mem_value = rombank[{bank_r, addr[10:0]}];
        else mem_value = ram[addr[12:0]];
    end

    assign data_out = mem_value;
    assign host_read = (host_addr < 14'h1800) ? rom6k[host_addr[12:0]] :
                       (host_addr < 14'h2000) ? rombank[{bank_r, host_addr[10:0]}] :
                                                ram[host_addr[12:0]];

    // Self-Scan refresh memory: 222 column bytes at 2021-20FE (inverted).
    genvar c;
    generate
        for (c = 0; c < 222; c = c + 1) begin : g_col
            assign display_col[c*8 +: 8] = ram[14'h0021 + c];
        end
    endgenerate
endmodule
