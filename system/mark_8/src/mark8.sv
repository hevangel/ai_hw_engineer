// Mark-8 Minicomputer system board (Radio-Electronics, July 1974).
//
// Integrates the repository's Intel 8008 pin-level CPU with the six Mark-8
// board functions: CPU interface, HI/LO address latches with manual control,
// 1101 memory boards, input multiplexer, output latch ports and the LED
// register display. See spec/spec.md for sources, the assumption ledger and
// the feature classification.
//
// `clk` is the 500 kHz CPU phase clock produced by the original 4 MHz crystal
// and divider. The two-phase waveform generation is inside intel_8008_native;
// the crystal/divider/monostable analog timing is not modeled.
module mark8 #(
    // Four fully populated 1 KiB memory boards by default.
    parameter int MEM_BYTES = 4096,
    // 0: reset leaves the 8008 at T1 with PC 0, as the Mark-8 start-up
    //    procedure assumes. 1: leave it STOPPED (silicon reset behavior).
    parameter bit BOOT_STOPPED = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    // Front-panel switch register and controls (levels; the momentary ones
    // are one-clock pulses from the host).
    input  logic [7:0]  sr,
    input  logic        run,          // RUN/SINGLE STEP: 1 = RUN, 0 = STEP
    input  logic        jam,          // INTERRUPT/JAM: 1 = JAM, 0 = INTERRUPT
    input  logic        lah,
    input  logic        lal,
    input  logic        deposit,
    input  logic        examine,
    input  logic        int_btn,      // INTERRUPT momentary switch
    input  logic        step,         // SINGLE STEP momentary switch
    input  logic        init,         // INIT/power-on reset of the CPU

    // External input ports (INP 0 and INP 1).
    input  logic [7:0]  in_port0,
    input  logic [7:0]  in_port1,

    // Host memory access for program loading, PEEK and tests.
    input  logic [13:0] host_mem_addr,
    input  logic [7:0]  host_mem_data,
    input  logic        host_mem_write,
    output logic [7:0]  host_mem_read,

    // LED register display (four groups of eight).
    output logic [7:0]  led_hi,
    output logic [7:0]  led_lo,
    output logic [7:0]  led_mem,
    output logic [7:0]  led_out0,

    // Output latches A-G (index 0 = the article's "output port 0").
    output logic [7:0]  out_latch0,
    output logic [7:0]  out_latch1,
    output logic [7:0]  out_latch2,
    output logic [7:0]  out_latch3,
    output logic [7:0]  out_latch4,
    output logic [7:0]  out_latch5,
    output logic [7:0]  out_latch6,
    output logic [4:0]  last_output_port,
    output logic [7:0]  last_output_data,

    // CPU observation.
    output logic [13:0] pc,
    output logic [7:0]  accumulator,
    output logic [3:0]  flags,
    output logic        halted,
    output logic        parked,
    output logic        retired,
    output logic [31:0] cycle_count,
    output logic [31:0] instruction_count
);
    // 8008 state codes (S2 S1 S0).
    localparam logic [2:0] S_T3 = 3'b001, S_T1 = 3'b010, S_T2 = 3'b100,
                           S_T1I = 3'b110;

    logic [2:0] s;
    logic       sync, d_oe;
    logic [7:0] d_i, d_o;

    // HI/LO address latches (SN74193 counters on the original board).
    logic [7:0] hi_latch, lo_latch;

    // Manual step and interrupt request latches.
    logic       step_pending, interrupt_req;

    // Output port latches A-G.
    logic [7:0] out_latch [0:6];

    // 1101 memory array.
    logic [7:0] memory [0:MEM_BYTES-1];

    // The board decodes the T2 byte held in the HI latch.
    logic [1:0] cc;
    logic [4:0] io_port;
    logic       mem_read_cycle, mem_write_cycle, io_read_cycle, io_write_cycle;
    logic       commit;
    logic [13:0] cpu_addr;
    logic [7:0]  mem_read_data;

    logic cpu_rst_n;
    logic cpu_ready;

    // Addressable-size helpers: the 8008 address is 14 bits, the implemented
    // memory is MEM_BYTES wide.
    localparam int MEM_ADDR_W = (MEM_BYTES > 1) ? $clog2(MEM_BYTES) : 1;
    localparam logic [13:0] MEM_LAST = 14'(MEM_BYTES - 1);
    logic [MEM_ADDR_W-1:0] cpu_idx, host_idx;

    assign cpu_rst_n = rst_n && !init;
    assign cc = hi_latch[7:6];
    assign io_port = hi_latch[4:0];
    assign cpu_addr = {hi_latch[5:0], lo_latch};

    // T3 is two clocks long; the CPU commits on the second (SYNC low).
    assign commit = (s == S_T3) && !sync;

    assign mem_read_cycle  = (s == S_T3) && (cc == 2'b00 || cc == 2'b10);
    assign mem_write_cycle = (s == S_T3) && (cc == 2'b11);
    assign io_read_cycle   = (s == S_T3) && (cc == 2'b01) && (io_port < 5'd8);
    assign io_write_cycle  = (s == S_T3) && (cc == 2'b01) && (io_port >= 5'd8);

    // READY is the front-panel speed control: RUN keeps it high, SINGLE STEP
    // raises it until the next machine cycle commits.
    assign cpu_ready = run || step_pending;

    assign cpu_idx = cpu_addr[MEM_ADDR_W-1:0];
    assign host_idx = host_mem_addr[MEM_ADDR_W-1:0];
    assign mem_read_data = (cpu_addr <= MEM_LAST) ? memory[cpu_idx] : 8'h00;
    assign host_mem_read = (host_mem_addr <= MEM_LAST) ? memory[host_idx] : 8'h00;
    assign parked = (s == 3'b000) || (s == 3'b011); // WAIT or STOPPED

    assign led_hi = hi_latch;
    assign led_lo = lo_latch;
    assign led_mem = mem_read_data;
    assign led_out0 = out_latch[0];
    assign out_latch0 = out_latch[0];
    assign out_latch1 = out_latch[1];
    assign out_latch2 = out_latch[2];
    assign out_latch3 = out_latch[3];
    assign out_latch4 = out_latch[4];
    assign out_latch5 = out_latch[5];
    assign out_latch6 = out_latch[6];

    // Interrupt cycle in progress: the jammed instruction byte must stay on
    // the bus for the whole T1I/T2/T3 machine cycle because the 8008 core
    // samples it at T3. Cleared when that cycle commits.
    logic int_cycle;
    always_ff @(posedge clk) begin
        if (!rst_n) int_cycle <= 1'b0;
        else if (s == S_T1I) int_cycle <= 1'b1;
        else if (s == S_T3 && !sync) int_cycle <= 1'b0;
    end

    // Data presented to the CPU.
    always_comb begin
        d_i = 8'h00;
        if (int_cycle) begin
            // Interrupt instruction port: the switch register.
            d_i = sr;
        end else if (s == S_T3 && !d_oe) begin
            if (mem_read_cycle) d_i = mem_read_data;
            else if (io_read_cycle)
                d_i = (io_port == 5'd0) ? in_port0 :
                      (io_port == 5'd1) ? in_port1 : 8'h00;
        end
    end

    intel_8008_native #(.BOOT_STOPPED(BOOT_STOPPED)) cpu (
        .clk, .rst_n(cpu_rst_n), .ready(cpu_ready), .interrupt_i(interrupt_req),
        .d_i, .d_o, .d_oe, .s, .sync, .retire(retired), .halted,
        .pc_debug(pc), .a_debug(accumulator), .flags_debug(flags)
    );

    // The next 14-bit manual address, used by DEPOSIT and EXAMINE.
    logic [13:0] next_addr;
    assign next_addr = cpu_addr + 14'd1;

    // Mark-8 output latch code: the 8008 core reports op[5:1] as io_port,
    // so OUT code MMM is io_port - 7. The 7442 decodes only codes 1-7
    // (latches A-G); codes 8-31 are undecoded and must not alias onto a
    // latch, so keep the full 5-bit difference and range-check it.
    logic [4:0] out_code;
    assign out_code = io_port - 5'd7;

`ifndef SYNTHESIS
    initial begin
        string image;
        for (int i = 0; i < MEM_BYTES; i++) memory[i] = 8'h00;
        if ($value$plusargs("image=%s", image)) $readmemh(image, memory);
    end
`endif

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            hi_latch <= 8'h00;
            lo_latch <= 8'h00;
            step_pending <= 1'b0;
            interrupt_req <= 1'b0;
            cycle_count <= 32'd0;
            instruction_count <= 32'd0;
            last_output_port <= 5'd0;
            last_output_data <= 8'd0;
            for (int i = 0; i < 7; i++) out_latch[i] <= 8'h00;
        end else begin
            // Address latches. In JAM + SINGLE STEP the front panel owns them
            // (the article requires those switch positions for LAH/LAL and
            // DEPOSIT/EXAMINE); otherwise they follow the CPU's T1/T2 bytes.
            if (jam && !run) begin
                if (deposit || examine) begin
                    if (deposit && cpu_addr <= MEM_LAST) memory[cpu_idx] <= sr;
                    hi_latch <= {hi_latch[7:6], next_addr[13:8]};
                    lo_latch <= next_addr[7:0];
                end else begin
                    if (lah) hi_latch <= sr;
                    if (lal) lo_latch <= sr;
                end
            end else begin
                if (d_oe && (s == S_T1 || s == S_T1I)) lo_latch <= d_o;
                if (d_oe && s == S_T2) hi_latch <= d_o;
            end

            // CPU memory write.
            if (mem_write_cycle && commit && cpu_addr <= MEM_LAST)
                memory[cpu_idx] <= d_o;

            // Host memory write (program loading and panel POKE).
            if (host_mem_write && host_mem_addr <= MEM_LAST)
                memory[host_idx] <= host_mem_data;

            // Output latch write (OUT cycles). Seven latches exist across
            // the two Output Ports boards; the eighth decoder output is not
            // usable and codes above 7 have no latch.
            if (io_write_cycle && commit && out_code >= 5'd1 && out_code <= 5'd7) begin
                out_latch[out_code[2:0] - 3'd1] <= lo_latch;
                last_output_port <= io_port;
                last_output_data <= lo_latch;
            end

            // Step request: one complete machine cycle. Drop it when the CPU
            // is STOPPED (a halted CPU never reaches T3, so the request could
            // never complete) and when INIT resets the machine; otherwise a
            // stale request would run a cycle on its own after INIT.
            if (init || commit || s == 3'b011) step_pending <= 1'b0;
            else if (step && !run) step_pending <= 1'b1;

            // Interrupt request: held until the jam cycle starts.
            if (int_btn) interrupt_req <= 1'b1;
            else if (s == S_T1I) interrupt_req <= 1'b0;

            if (commit) cycle_count <= cycle_count + 32'd1;
            if (retired) instruction_count <= instruction_count + 32'd1;
        end
    end

`ifdef FORMAL
    // Basic invariants of the board control.
    logic f_past_valid = 1'b0;
    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (!f_past_valid) assume(!rst_n);
        if (f_past_valid && rst_n) begin
            // The CPU is only allowed to run in RUN mode or for a pending step.
            assert(cpu_ready == (run || step_pending));
            // A pending single step always releases the CPU.
            if (step_pending && !run) assert(cpu_ready);
        end
    end
`endif
endmodule
