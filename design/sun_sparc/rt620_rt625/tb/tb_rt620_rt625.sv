// Simulation testbench for Ross hyperSPARC (RT620 / RT625 CMTU)
// 3-region 36-bit physical memory map:
//   - mem_low  : 256 KiB @ 0x0_0000_0000..0x0_0003_FFFF
//   - mem_hi   :  16 KiB @ 0x2_0000_0000..0x2_0000_3FFF
//   - mem_prom :  16 KiB @ 0xF_F000_0000..0xF_F000_3FFF (Boot Mode I-fetch region)
// Any access outside these three regions returns bus_err = 1.
// Supports +HEX=<file>, +PROM_HEX=<file>, +MAX_CYCLES=<n>, +HALT_PC=<hex>,
// +IRQ_AT_RET=<n>, +IRQ_LVL=<n>.

`timescale 1ns/1ps

module tb_rt620_rt625;
    localparam int LOW_WORDS  = 65536; // 256 KiB
    localparam int HI_WORDS   = 4096;  // 16 KiB
    localparam int PROM_WORDS = 4096;  // 16 KiB

    logic clk;
    logic rst_n;

    logic        bus_req;
    logic        bus_we;
    logic        bus_lock;
    logic [7:0]  bus_asi;
    logic [35:0] bus_addr;
    logic [31:0] bus_wdata;
    logic [3:0]  bus_be;
    logic        bus_ready;
    logic [31:0] bus_rdata;
    logic        bus_err;

    logic [3:0]  irl;
    logic        error_mode;
    logic        retire_valid;
    logic [31:0] retire_pc;
    logic [31:0] retire_inst;
    logic        retire_trap;
    logic [7:0]  retire_tt;
    logic [31:0] dbg_psr;
    logic [31:0] dbg_wim;
    logic [31:0] dbg_tbr;
    logic [31:0] dbg_y;
    logic [31:0] dbg_mcr;
    logic [31:0] dbg_sfsr;
    logic [31:0] dbg_sfar;

    logic [31:0] mem_low  [0:LOW_WORDS-1];
    logic [31:0] mem_hi   [0:HI_WORDS-1];
    logic [31:0] mem_prom [0:PROM_WORDS-1];

    rt620_rt625_core #(
        .NWINDOWS        (8),
        .PSR_VER         (4'hF),
        .MBUS_MID        (4'h0),
        .BOOT_MODE_RESET (1'b0)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .bus_req      (bus_req),
        .bus_we       (bus_we),
        .bus_lock     (bus_lock),
        .bus_asi      (bus_asi),
        .bus_addr     (bus_addr),
        .bus_wdata    (bus_wdata),
        .bus_be       (bus_be),
        .bus_ready    (bus_ready),
        .bus_rdata    (bus_rdata),
        .bus_err      (bus_err),
        .irl          (irl),
        .error_mode   (error_mode),
        .retire_valid (retire_valid),
        .retire_pc    (retire_pc),
        .retire_inst  (retire_inst),
        .retire_trap  (retire_trap),
        .retire_tt    (retire_tt),
        .dbg_psr      (dbg_psr),
        .dbg_wim      (dbg_wim),
        .dbg_tbr      (dbg_tbr),
        .dbg_y        (dbg_y),
        .dbg_mcr      (dbg_mcr),
        .dbg_sfsr     (dbg_sfsr),
        .dbg_sfar     (dbg_sfar)
    );

    // 50 MHz clock (20 ns period)
    initial clk = 1'b0;
    always #10 clk = ~clk;

    logic sel_low, sel_hi, sel_prom;
    assign sel_low  = (bus_addr[35:18] == 18'h0_0000);
    assign sel_hi   = (bus_addr[35:14] == 22'h08_0000); // 0x2_0000_0000..0x2_0000_3FFF
    assign sel_prom = (bus_addr[35:14] == 22'h3F_C000); // 0xF_F000_0000..0xF_F000_3FFF

    assign bus_ready = bus_req;
    assign bus_err   = bus_req && !(sel_low || sel_hi || sel_prom);

    always_comb begin
        if (sel_low)
            bus_rdata = mem_low[bus_addr[17:2]];
        else if (sel_hi)
            bus_rdata = mem_hi[bus_addr[13:2]];
        else if (sel_prom)
            bus_rdata = mem_prom[bus_addr[13:2]];
        else
            bus_rdata = 32'd0;
    end

    always_ff @(posedge clk) begin
        if (bus_req && bus_we && !bus_err) begin
            if (sel_low) begin
                if (bus_be[3]) mem_low[bus_addr[17:2]][31:24] <= bus_wdata[31:24];
                if (bus_be[2]) mem_low[bus_addr[17:2]][23:16] <= bus_wdata[23:16];
                if (bus_be[1]) mem_low[bus_addr[17:2]][15:8]  <= bus_wdata[15:8];
                if (bus_be[0]) mem_low[bus_addr[17:2]][7:0]   <= bus_wdata[7:0];
            end else if (sel_hi) begin
                if (bus_be[3]) mem_hi[bus_addr[13:2]][31:24] <= bus_wdata[31:24];
                if (bus_be[2]) mem_hi[bus_addr[13:2]][23:16] <= bus_wdata[23:16];
                if (bus_be[1]) mem_hi[bus_addr[13:2]][15:8]  <= bus_wdata[15:8];
                if (bus_be[0]) mem_hi[bus_addr[13:2]][7:0]   <= bus_wdata[7:0];
            end else if (sel_prom) begin
                if (bus_be[3]) mem_prom[bus_addr[13:2]][31:24] <= bus_wdata[31:24];
                if (bus_be[2]) mem_prom[bus_addr[13:2]][23:16] <= bus_wdata[23:16];
                if (bus_be[1]) mem_prom[bus_addr[13:2]][15:8]  <= bus_wdata[15:8];
                if (bus_be[0]) mem_prom[bus_addr[13:2]][7:0]   <= bus_wdata[7:0];
            end
            $display("MEMW addr=%09x asi=%02x be=%04b data=%08x lock=%b",
                     bus_addr, bus_asi, bus_be, bus_wdata, bus_lock);
        end
    end

    string hex_file;
    string prom_hex_file;
    int    prom_en;
    int    max_cycles;
    int    halt_pc_en;
    logic [31:0] halt_pc;
    int    irq_at_ret;
    int    irq_at_ret_en;
    int    irq_lvl;
    int    irq_fired;
    int    ret_count;
    int    cycles;
    int    i;

    initial begin
        for (i = 0; i < LOW_WORDS; i = i + 1)
            mem_low[i] = 32'h0100_0000; // NOP
        for (i = 0; i < HI_WORDS; i = i + 1)
            mem_hi[i] = 32'd0;
        for (i = 0; i < PROM_WORDS; i = i + 1)
            mem_prom[i] = 32'h0100_0000; // NOP

        if (!$value$plusargs("HEX=%s", hex_file)) begin
            $display("ERROR: missing +HEX=<file>");
            $finish;
        end
        $readmemh(hex_file, mem_low);

        prom_en = $value$plusargs("PROM_HEX=%s", prom_hex_file);
        if (prom_en != 0)
            $readmemh(prom_hex_file, mem_prom);

        if (!$value$plusargs("MAX_CYCLES=%d", max_cycles))
            max_cycles = 50000;

        halt_pc_en    = $value$plusargs("HALT_PC=%h", halt_pc);
        irq_at_ret_en = $value$plusargs("IRQ_AT_RET=%d", irq_at_ret);
        if (!$value$plusargs("IRQ_LVL=%d", irq_lvl))
            irq_lvl = 0;

        irl       = 4'd0;
        irq_fired = 0;
        ret_count = 0;
        rst_n     = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        for (cycles = 0; cycles < max_cycles; cycles = cycles + 1) begin
            @(posedge clk);
            if (retire_valid) begin
                $display("RET pc=%08x inst=%08x trap=%b tt=%02x psr=%08x wim=%08x tbr=%08x y=%08x mcr=%08x sfsr=%08x sfar=%08x",
                         retire_pc, retire_inst, retire_trap, retire_tt,
                         dbg_psr, dbg_wim, dbg_tbr, dbg_y, dbg_mcr, dbg_sfsr, dbg_sfar);
                ret_count = ret_count + 1;

                if (retire_trap && (retire_tt[7:4] == 4'h1)) begin
                    irl       = 4'd0;
                    irq_fired = 1;
                end else if ((irq_at_ret_en != 0) && (irq_fired == 0) && (ret_count == irq_at_ret)) begin
                    irl = irq_lvl[3:0];
                end

                if ((halt_pc_en != 0) && (retire_pc == halt_pc) && !retire_trap) begin
                    $display("HALT pc=%08x cycles=%0d", retire_pc, cycles);
                    $finish;
                end
            end
            if (error_mode) begin
                $display("ERRMODE cycles=%0d psr=%08x tbr=%08x", cycles, dbg_psr, dbg_tbr);
                $finish;
            end
        end
        $display("TIMEOUT cycles=%0d", max_cycles);
        $finish;
    end
endmodule
