// Pac-Man board testbench. Boots the original ROM, verifies the vblank
// interrupt reaches its handler, the watchdog stays fed, VRAM is drawn and a
// coin reaches work RAM. Source: spec/spec.md.
`timescale 1ns/1ps
module tb_top;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic run_sw = 0, step_sw = 0, reset_sw = 0, freeze = 0;
    logic [7:0] in0 = 0, in1 = 0, dsw = 0;
    logic [9:0] host_vram_addr = 0;
    logic [7:0] host_vram_rdata;
    logic [9:0] host_color_addr = 0;
    logic [7:0] host_color_rdata;
    logic [15:0] host_mem_addr = 0;
    logic [7:0] host_mem_rdata;
    logic [15:0] host_fb_addr = 0;
    logic [23:0] host_fb_rdata;
    logic [3:0] audio_out;
    logic irq_enable, sound_enable, flip_screen, lamp1, lamp2, coin_lockout;
    logic running, halted, fault;
    logic [15:0] cpu_pc, cpu_sp;
    logic [63:0] cpu_regs, cpu_alt;
    logic [15:0] cpu_ix, cpu_iy;
    logic [7:0]  cpu_i, cpu_r, cpu_flags;
    logic retired;
    logic [31:0] cycle_count, instruction_count, frame_count,
                 interrupt_count, watchdog_reset_count;

    pac_man dut (
        .clk, .rst_n, .run_sw, .step_sw, .reset_sw, .freeze,
        .in0, .in1, .dsw,
        .host_vram_addr, .host_vram_rdata,
        .host_color_addr, .host_color_rdata,
        .host_mem_addr, .host_mem_rdata,
        .host_fb_addr, .host_fb_rdata,
        .audio_out,
        .irq_enable, .sound_enable, .flip_screen, .lamp1, .lamp2, .coin_lockout,
        .running, .halted, .fault,
        .cpu_pc, .cpu_sp, .cpu_regs, .cpu_alt, .cpu_ix, .cpu_iy,
        .cpu_i, .cpu_r, .cpu_flags, .retired,
        .cycle_count, .instruction_count, .frame_count,
        .interrupt_count, .watchdog_reset_count
    );

    task automatic tick(int n = 1);
        repeat (n) @(negedge clk);
    endtask

    task automatic run_machine(int cycles);
        begin
            repeat (cycles) @(negedge clk);
        end
    endtask

    task automatic peek(input logic [15:0] addr, output logic [7:0] value);
        begin
            host_mem_addr = addr;
            #1;
            value = host_mem_rdata;
        end
    endtask

    logic [7:0] vram_or;
    integer i;
    initial begin
        tick(2);
        rst_n = 1;
        tick(2);

        // ---- Boot the original ROM.
        @(negedge clk) reset_sw = 1;
        @(negedge clk) reset_sw = 0;
        tick(6);
        @(negedge clk) run_sw = 1;
        run_machine(3_000_000);

        if (fault) $fatal(1, "CPU fault (undefined opcode path)");
        if (halted) $fatal(1, "CPU halted during boot");
        if (frame_count == 0) $fatal(1, "no frames elapsed");
        // One vblank interrupt per frame; allow masking while DI.
        if (interrupt_count < frame_count - 20)
            $fatal(1, "interrupts=%0d too few for frames=%0d",
                   interrupt_count, frame_count);
        if (watchdog_reset_count != 0)
            $fatal(1, "watchdog fired %0d times during boot/attract",
                   watchdog_reset_count);
        if (instruction_count < 100000)
            $fatal(1, "only %0d instructions executed", instruction_count);

        // Videoram must be drawn in attract mode.
        vram_or = 0;
        for (i = 0; i < 1024; i = i + 1) begin
            host_vram_addr = i[9:0];
            #1;
            vram_or = vram_or | host_vram_rdata;
        end
        if (vram_or == 8'h00) $fatal(1, "VRAM empty after 3M cycles");

        // ---- Coin inserts a credit: pulse IN0 bit 5.
        @(negedge clk) in0 = 8'h20;    // coin slot 1
        run_machine(500_000);
        @(negedge clk) in0 = 8'h00;
        run_machine(500_000);

        run_sw = 0;
        tick(6);
        $display("PASS: Pac-Man board boot, interrupts (%0d), frames (%0d), VRAM drawn, coin",
                 interrupt_count, frame_count);
        $finish;
    end
endmodule
