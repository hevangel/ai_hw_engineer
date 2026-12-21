// Pac-Man storage model: 16 KiB ROM, 1 KiB videoram, 1 KiB colorram,
// ~2 KiB work RAM and 16 bytes of sprite-control RAM. Like the Space
// Invaders board, storage is an explicit external interface blackboxed by
// synthesis; the CPU read is combinational against the stable transfer
// address and the registered write request executes here on the following
// edge. Reads outside the decoded storage return FFh.
module pac_man_memory (
    input  logic        clk,
    input  logic [15:0] cpu_addr,
    output logic [7:0]  cpu_rdata,
    input  logic [15:0] waddr,
    input  logic [7:0]  wdata,
    input  logic        we,
    // Host window over videoram 0x4000-0x43FF (0..1023).
    input  logic [9:0]  host_vram_addr,
    output logic [7:0]  host_vram_rdata,
    // Host window over colorram 0x4400-0x47FF (0..1023).
    input  logic [9:0]  host_color_addr,
    output logic [7:0]  host_color_rdata,
    // Video scanout windows over videoram and colorram.
    input  logic [9:0]  video_tile_addr,
    output logic [7:0]  video_tile_rdata,
    input  logic [9:0]  video_color_addr,
    output logic [7:0]  video_color_rdata,
    // Full-memory debug read (0x0000-0x4FFF).
    input  logic [15:0] dbg_addr,
    output logic [7:0]  dbg_rdata
);
    logic [7:0] rom   [0:16383];
    logic [7:0] vram  [0:1023];   // 4000h-43FFh
    logic [7:0] color [0:1023];   // 4400h-47FFh
    logic [7:0] ram   [0:2031];   // 4800h-4FEFh
    logic [7:0] spr   [0:15];     // 4FF0h-4FFFh sprite control
    string rom_image;

    function automatic logic [7:0] read_eff(input logic [15:0] a);
        read_eff = 8'hff;
        if (a < 16'h4000) begin
            read_eff = rom[a[13:0]];                 // 0000h-3FFFh ROM
        end else if (a < 16'h4400) begin
            read_eff = vram[a[9:0]];                 // 4000h-43FFh
        end else if (a < 16'h4800) begin
            read_eff = color[a[9:0]];                // 4400h-47FFh
        end else if (a < 16'h4ff0) begin
            read_eff = ram[a - 16'h4800];             // 4800h-4FEFh
        end else begin
            read_eff = spr[a[3:0]];                  // 4FF0h-4FFFh
        end
    endfunction

    always_comb begin
        cpu_rdata = read_eff(cpu_addr);
        dbg_rdata = read_eff(dbg_addr);
    end

    assign host_vram_rdata  = vram[host_vram_addr];
    assign host_color_rdata = color[host_color_addr];
    assign video_tile_rdata  = vram[video_tile_addr];
    assign video_color_rdata = color[video_color_addr];

    always_ff @(posedge clk) begin
        if (we) begin
            if (waddr < 16'h4000) begin
                // ROM: writes ignored.
            end else if (waddr < 16'h4400) begin
                vram[waddr[9:0]] <= wdata;
            end else if (waddr < 16'h4800) begin
                color[waddr[9:0]] <= wdata;
            end else if (waddr < 16'h4ff0) begin
                ram[waddr - 16'h4800] <= wdata;
            end else begin
                spr[waddr[3:0]] <= wdata;
            end
        end
    end

    initial begin
        for (integer i = 0; i < 16384; i = i + 1) rom[i] = 8'hff;
        for (integer i = 0; i < 1024;  i = i + 1) vram[i] = 8'd0;
        for (integer i = 0; i < 1024;  i = i + 1) color[i] = 8'd0;
        for (integer i = 0; i < 2032;  i = i + 1) ram[i] = 8'd0;
        for (integer i = 0; i < 16;    i = i + 1) spr[i] = 8'd0;
        if ($value$plusargs("rom=%s", rom_image))
            $readmemh(rom_image, rom);
    end
endmodule
