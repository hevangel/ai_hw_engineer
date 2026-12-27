// Intel SIM8-01 board model (issue #448).
//
// Functional model of the SIM8-01 microcomputer board as documented in
// the Intel MCS-8 User's Manual (Rev 2, Nov 1972 and Rev 4, Nov 1973):
// an 8008-1 CPU, 2K x 8 PROM sockets (1702/1702A), 1K x 8 static RAM
// (1101), two input ports, four output ports and an ASR-33 teletype
// interface. See spec/spec.md for the source register and the modeling
// choices.
//
// Board-level features implemented:
//   - pin-level 8008 (intel_8008_native) with BOOT_STOPPED: the CPU
//     stays in STOPPED after reset and is started with the documented
//     interrupt procedure (jam RST, then jam NOP).
//   - 3404-style address latches and cycle decode (T1 low byte, T2 high
//     byte + cycle code) with the factory memory map: ROM 0x000-0x7FF,
//     RAM 0x800-0xBFF, expansion 0xC00+ (parameterized).
//   - input ports 0/1, output ports 0-3 (complementing latches, as
//     documented), TTY serial interface, interrupt paths (direct and
//     STOPPED-gated start-character sensing), single-step READY.
module sim8_01 #(
    parameter bit BOOT_STOPPED = 1'b1,
    parameter bit TTY_INT_STOP_ONLY = 1'b1,
    parameter int  BIT_CLOCKS = 4545
) (
    input  logic clk,
    input  logic rst_n,
    // host / front panel control
    input  logic ready_single_step,     // READY: 0 = wait
    input  logic ext_interrupt,         // J1-50/53 push button
    input  logic [7:0] int_jam,         // interrupt instruction jam bus
    // teletype host interface
    input  logic tty_rx_push,
    input  logic [7:0] tty_rx_data,
    output logic [7:0] tty_tx_data,
    output logic tty_tx_valid,
    output logic [7:0] tty_rx_line,      // bit0 = line level
    output logic tty_rx_busy,           // receive frame in progress
    output logic tape_reader_ctl,        // output port 3 bit 0 relay state
    // memory host access (parked only)
    input  logic [13:0] host_mem_addr,
    output logic [7:0] host_mem_read,
    input  logic [7:0] host_mem_data,
    input  logic host_mem_write,
    // debug / state
    output logic [13:0] pc,
    output logic [7:0] accumulator,
    output logic [3:0] flags,
    output logic halted,
    output logic retired,
    output logic [13:0] bus_addr,
    output logic [7:0] bus_data,
    output logic bus_mem_read,
    output logic bus_mem_write,
    output logic bus_io_read,
    output logic bus_io_write,
    output logic [31:0] cycle_count,
    output logic [31:0] instruction_count,
    output logic [7:0] out_port [0:3],
    output logic [4:0] last_output_port,
    output logic [7:0] last_output_data,
    output logic cpu_parked,
    output logic [2:0] dbg_s,
    output logic dbg_irq,
    output logic dbg_t1i,
    output logic [7:0] dbg_di,
    output logic [39:0] dbg_phases
);
    localparam logic [2:0] S_WAIT = 3'b000, S_T3 = 3'b001, S_T1 = 3'b010,
                           S_STOP = 3'b011, S_T2 = 3'b100,
                           S_T1I = 3'b110;

    logic [7:0] rom [0:2047];
    logic [7:0] ram [0:1023];
    logic [7:0] output_latch [0:3];
    logic [13:0] mem_addr;
    logic [7:0] lo, hi;
    logic [1:0] cc;
    logic [4:0] io_port;
    logic mem_read, mem_write, io_read, io_write;
    logic [7:0] mem_data_i, io_data_i;
    logic [7:0] d_i, d_o;
    logic d_oe;
    logic [2:0] s;
    logic sync;
    logic commit;
    logic tx_line, reader_ctl;
    logic rx_line;
    logic [7:0] rx_line_hi;
    logic tty_tx_valid_s;
    logic [7:0] tty_tx_data_s;
    logic tty_rx_busy_s;
    string image;
    integer i;

    initial begin
        for (i = 0; i < 2048; i = i + 1) rom[i] = 8'hFF;
        for (i = 0; i < 1024; i = i + 1) ram[i] = 8'd0;
        for (i = 0; i < 4; i = i + 1) output_latch[i] = 8'hFF;
        if ($value$plusargs("rom=%s", image)) $readmemh(image, rom);
        if ($value$plusargs("rom_abs=%s", image)) $readmemh(image, rom);
        if ($value$plusargs("ram=%s", image)) $readmemh(image, ram);
        if ($value$plusargs("ram_abs=%s", image)) $readmemh(image, ram);
    end

    assign commit = s == S_T3 && !sync;
    assign cc = hi[7:6];
    assign mem_addr = {hi[5:0], lo};
    assign io_port = hi[4:0];
    assign mem_read = commit && (cc == 2'b00 || cc == 2'b10);
    assign mem_write = commit && cc == 2'b11;
    assign io_read = commit && cc == 2'b01 && io_port < 5'd8;
    assign io_write = commit && cc == 2'b01 && io_port >= 5'd8 && io_port < 5'd12;

    logic rom_sel, ram_sel;
    assign rom_sel = mem_addr < 14'h800;
    assign ram_sel = mem_addr >= 14'h800 && mem_addr < 14'hC00;

    assign mem_data_i = rom_sel ? rom[mem_addr[10:0]] :
                        ram_sel ? ram[mem_addr[9:0]] : 8'h00;

    // TTY receive line delivered to input port 0 bit 0.
    assign rx_line_hi = {7'd0, rx_line};
    assign tty_rx_line = rx_line_hi;

    // Input port 0 bit 0 follows the TTY receive line. Input port 1 is
    // hardwired to 0 on the base board (it is used by the optional
    // MP7-03 PROM programmer only).
    assign io_data_i = io_read && io_port == 5'd0 ? rx_line_hi : 8'd0;

    // Data bus: the interrupt jam bus replaces the CPU-driven bus during
    // the whole T1I interrupt cycle (interrupt instruction port), so the
    // CPU decodes the jammed instruction when it commits the fetch.
    assign d_i = t1i_inflight ? int_jam :
                 (s == S_T3 && !d_oe) ?
                     ((cc == 2'b00 || cc == 2'b10) ? mem_data_i :
                      (cc == 2'b01 && io_port < 5'd8) ? io_data_i : 8'd0)
                 : 8'd0;

    logic interrupt_i;
    intel_8008_native #(.BOOT_STOPPED(BOOT_STOPPED)) cpu (
        .clk, .rst_n,
        .ready(ready_single_step),
        .interrupt_i(interrupt_i),
        .d_i, .d_o, .d_oe, .s, .sync,
        .retire(retired), .halted, .pc_debug(pc),
        .a_debug(accumulator), .flags_debug(flags)
    );

    // Interrupt latch (A33 on the board): set by the start-character
    // falling edge (jumper B path through A15, gated to STOPPED) or by
    // the external interrupt push button; cleared by T1I at the commit
    // of the injected instruction fetch, as the board's latch is reset
    // by T1I.
    logic int_req_ff;
    logic t1i_inflight;
    logic rx_fall;
    logic rx_line_d;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rx_line_d <= 1'b1;
        end else begin
            rx_line_d <= rx_line;
        end
    end
    assign rx_fall = rx_line_d && !rx_line;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            int_req_ff <= 1'b0;
            t1i_inflight <= 1'b0;
        end else begin
            if (s == S_T1I) t1i_inflight <= 1'b1;
            else if (commit) t1i_inflight <= 1'b0;
            if (ext_interrupt || (rx_fall && (TTY_INT_STOP_ONLY ? (s == S_STOP) : 1'b1))) begin
                int_req_ff <= 1'b1;
            end else if (commit && t1i_inflight) begin
                int_req_ff <= 1'b0;
            end
        end
    end
    assign interrupt_i = int_req_ff;

    always_ff @(posedge clk) begin
        if (d_oe && (s == S_T1 || s == S_T1I)) lo <= d_o;
        if (d_oe && s == S_T2) hi <= d_o;
    end

    // Output port latches (complementing) and counters.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (integer j = 0; j < 4; j = j + 1) output_latch[j] <= 8'hFF;
            last_output_port <= 5'd0;
            last_output_data <= 8'd0;
            cycle_count <= 32'd0;
            instruction_count <= 32'd0;
        end else begin
            if (io_write) begin
                output_latch[io_port[1:0]] <= ~lo;
                last_output_port <= io_port;
                last_output_data <= lo;
            end
            if (commit) cycle_count <= cycle_count + 32'd1;
            if (retired) instruction_count <= instruction_count + 32'd1;
        end
    end

    assign out_port[0] = output_latch[0];
    assign out_port[1] = output_latch[1];
    assign out_port[2] = output_latch[2];
    assign out_port[3] = output_latch[3];

    // The transmit line and tape reader control are taken from the
    // software-written port values, not from the complementing latches:
    // the documented transistor stages restore the polarity, so the wire
    // follows the value the program wrote (1 = mark / reader on, 0 =
    // space / reader off). The latches remain available as the documented
    // complementing LED data.
    assign tx_line = ~output_latch[2][0];
    assign reader_ctl = ~output_latch[3][0];

    tty_interface #(.BIT_CLOCKS(BIT_CLOCKS)) tty (
        .clk, .rst_n,
        .rx_push(tty_rx_push), .rx_data(tty_rx_data),
        .rx_line, .rx_busy(tty_rx_busy_s),
        .tx_line, .tx_byte_valid(tty_tx_valid_s), .tx_byte(tty_tx_data_s)
    );
    assign tty_tx_data = tty_tx_data_s;
    assign tty_tx_valid = tty_tx_valid_s;
    assign tty_rx_busy = tty_rx_busy_s;
    assign tape_reader_ctl = reader_ctl;

    // Memory host access (parked only; the host must pause the CPU).
    logic host_wr_pend;
    logic [13:0] host_wr_addr;
    logic [7:0] host_wr_data;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            host_wr_pend <= 1'b0;
        end else begin
            if (host_mem_write) begin
                host_wr_pend <= 1'b1;
                host_wr_addr <= host_mem_addr;
                host_wr_data <= host_mem_data;
            end
            if (host_wr_pend && !mem_write) begin
                if (host_wr_addr < 14'h800) rom[host_wr_addr[10:0]] <= host_wr_data;
                else if (host_wr_addr < 14'hC00) ram[host_wr_addr[9:0]] <= host_wr_data;
                if (!host_mem_write) host_wr_pend <= 1'b0;
            end
        end
    end

    logic mem_write_pend;
    logic [13:0] mem_wr_addr;
    logic [7:0] mem_wr_data;

    always_ff @(posedge clk) begin
        if (mem_write) begin
            mem_write_pend <= 1'b1;
            mem_wr_addr <= mem_addr;
            mem_wr_data <= d_o;
        end else if (!commit) begin
            mem_write_pend <= 1'b0;
        end
        if (mem_write_pend && !mem_write) begin
            if (mem_wr_addr >= 14'h800 && mem_wr_addr < 14'hC00)
                ram[mem_wr_addr[9:0]] <= mem_wr_data;
        end
    end

    assign host_mem_read = host_mem_addr < 14'h800 ? rom[host_mem_addr[10:0]] :
                           host_mem_addr < 14'hC00 ? ram[host_mem_addr[9:0]] : 8'h00;

    logic [39:0] phase_count;
    always_ff @(posedge clk) begin
        if (!rst_n) phase_count <= 40'd0;
        else phase_count <= phase_count + 40'd1;
    end

    assign cpu_parked = s == S_WAIT || s == S_STOP;
    assign dbg_s = s;
    assign dbg_irq = int_req_ff;
    assign dbg_t1i = t1i_inflight;
    assign dbg_di = d_i;
    assign dbg_phases = phase_count;
    assign bus_addr = mem_addr;
    assign bus_data = mem_write ? d_o : mem_data_i;
    assign bus_mem_read = mem_read;
    assign bus_mem_write = mem_write;
    assign bus_io_read = io_read;
    assign bus_io_write = io_write;
endmodule
