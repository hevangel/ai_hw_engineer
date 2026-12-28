// Simulation testbench for Fujitsu MB86900 SPARC V7 Integer Unit
// Loads a big-endian hex image via +HEX=<file>, optional +MAX_CYCLES=<n>,
// optional +IRQ_AT_PC=<hex_pc>, +IRQ_LVL=<dec>, and +HALT_PC=<hex_pc>.
// Emits structured retire trace lines for differential comparison with sparc_v7_oracle.py.

`timescale 1ns/1ps

module tb_mb86900;
    localparam int MEM_WORDS = 16384; // 64 KiB

    logic clk;
    logic rst_n;

    logic        bus_req;
    logic        bus_we;
    logic        bus_lock;
    logic [7:0]  bus_asi;
    logic [31:0] bus_addr;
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

    logic [31:0] mem [0:MEM_WORDS-1];

    mb86900_core #(.NWINDOWS(7)) dut (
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
        .dbg_y        (dbg_y)
    );

    // 16.67 MHz clock period ~60 ns
    initial clk = 1'b0;
    always #30 clk = ~clk;

    // Single-cycle synchronous RAM response
    assign bus_ready = bus_req;
    assign bus_err   = 1'b0;

    wire [13:0] word_idx = bus_addr[15:2];
    assign bus_rdata = mem[word_idx];

    always_ff @(posedge clk) begin
        if (bus_req && bus_we) begin
            if (bus_be[3]) mem[word_idx][31:24] <= bus_wdata[31:24];
            if (bus_be[2]) mem[word_idx][23:16] <= bus_wdata[23:16];
            if (bus_be[1]) mem[word_idx][15:8]  <= bus_wdata[15:8];
            if (bus_be[0]) mem[word_idx][7:0]   <= bus_wdata[7:0];
            $display("MEMW addr=%08x asi=%02x be=%b data=%08x lock=%b",
                     bus_addr, bus_asi, bus_be, bus_wdata, bus_lock);
        end
    end

    string hex_file;
    int    max_cycles;
    int    halt_pc_en;
    logic [31:0] halt_pc;
    int    cycles;
    int    i;

    initial begin
        for (i = 0; i < MEM_WORDS; i = i + 1)
            mem[i] = 32'h0100_0000; // NOP

        if (!$value$plusargs("HEX=%s", hex_file)) begin
            $display("ERROR: missing +HEX=<file>");
            $finish;
        end
        $readmemh(hex_file, mem);

        if (!$value$plusargs("MAX_CYCLES=%d", max_cycles))
            max_cycles = 2000;

        halt_pc_en = $value$plusargs("HALT_PC=%h", halt_pc);

        irl   = 4'd0;
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        for (cycles = 0; cycles < max_cycles; cycles = cycles + 1) begin
            @(posedge clk);
            if (retire_valid) begin
                $display("RET pc=%08x inst=%08x trap=%b tt=%02x psr=%08x wim=%08x tbr=%08x y=%08x",
                         retire_pc, retire_inst, retire_trap, retire_tt,
                         dbg_psr, dbg_wim, dbg_tbr, dbg_y);
                if (halt_pc_en && retire_pc == halt_pc && !retire_trap) begin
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
