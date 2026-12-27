// MCM/70 whole-system integration. Source: spec/spec.md.
//
// The Intel 8008 (repository core, native pin-level top through the board bus
// wrapper) with the MCM/70's own boards behind it:
//   - memory: 6 KiB fixed ROM, 2 KiB banked ROM window, 8 KiB RAM, with the
//     Self-Scan refresh memory living in RAM at 2021-20FE;
//   - I/O decode: keyboard (INP 0), system control (INP 1), device status
//     (INP 2), cassette data (INP 3), ROM bank (OUT 8), device select
//     (OUT 9), device control (OUT 10), device data (OUT 11), display
//     column strobe (OUT 31) and the short delay (OUT 7);
//   - peripherals: keyboard matrix, two cassette drives, the MCP-132 printer
//     port, and the START/power model (the machine has no on/off switch).
//
// The CPU is not modified here. Any 8008 defect found belongs in a separate
// 8008 issue with its own regression.
module mcm_70 #(
    parameter [8*256-1:0] ROM6K_PATH = "media/ROM6k.hex",
    parameter [8*256-1:0] ROMBANK_PATH = "media/ROMs0-C.hex"
) (
    input  logic          clk,
    input  logic          rst_n,
    input  logic          start_key,      // START: powers the machine on
    input  logic          cpu_enable,     // panel run/halt (bus READY)
    // Keyboard
    input  logic          key_push,
    input  logic [7:0]    key_code,
    output logic          key_full,
    output logic          key_empty,
    // Host memory access (debug view, firmware preload)
    input  logic          host_mem_write,
    input  logic [13:0]   host_mem_addr,
    input  logic [7:0]    host_mem_data,
    output logic [7:0]    host_mem_read,
    // Printer port (MCP-132)
    output logic          printer_strobe,
    output logic [7:0]    printer_data,
    // Cassette drives
    input  logic          tape0_loaded,
    input  logic          tape1_loaded,
    input  logic          tape0_host_write,
    input  logic [13:0]   tape0_host_addr,
    input  logic [7:0]    tape0_host_data,
    output logic [7:0]    tape0_host_read,
    input  logic          tape1_host_write,
    input  logic [13:0]   tape1_host_addr,
    input  logic [7:0]    tape1_host_data,
    output logic [7:0]    tape1_host_read,
    output logic [7:0]    tape0_status,
    output logic [7:0]    tape1_status,
    output logic [13:0]   tape0_head,
    output logic [13:0]   tape1_head,
    // Debug / frontend
    output logic [13:0]   pc,
    output logic [7:0]    accumulator,
    output logic [3:0]    flags,
    output logic          halted,
    output logic          retired,
    output logic [13:0]   bus_addr,
    output logic [7:0]    bus_data,
    output logic          bus_mem_read,
    output logic          bus_write,
    output logic          bus_io_read,
    output logic          bus_io_write,
    output logic [4:0]    io_port,
    output logic [3:0]    rom_bank,
    output logic [7:0]    selected_device,
    output logic [1775:0] display,   // 222 column bytes, column 0 in bits 7:0
    output logic [31:0]   instruction_count,
    output logic [31:0]   cycle_count,
    output logic          machine_on,
    output logic          cpu_parked
);
    logic [13:0] mem_addr;
    logic        mem_read, mem_write;
    logic [7:0]  mem_data_i, mem_data_o;
    logic        io_read, io_write;
    logic [7:0]  io_data_i, io_data_o;
    logic        commit;

    logic [7:0]  device_r;
    logic        bank_write;
    logic        power_off_pulse;
    logic        cpu_reset;

    assign selected_device = device_r;
    assign io_port = io_port_w;

    // Power model: START turns the machine on; []OFF (INP 1 with A=2) turns
    // it off and resets the CPU (MCM/70 has no on/off switch).
    logic machine_on_r;
    always_ff @(posedge clk) begin
        if (!rst_n) machine_on_r <= 1'b0;
        else if (start_key) machine_on_r <= 1'b1;
        else if (power_off_pulse) machine_on_r <= 1'b0;
    end
    assign machine_on = machine_on_r;

    logic [1:0] power_off_cnt;
    always_ff @(posedge clk) begin
        if (!rst_n) power_off_cnt <= 2'd0;
        else if (power_off_pulse) power_off_cnt <= 2'd3;
        else if (power_off_cnt != 2'd0) power_off_cnt <= power_off_cnt - 2'd1;
    end
    assign cpu_reset = power_off_cnt != 2'd0;

    intel_8008_bus #(.BOOT_STOPPED(1'b0)) cpu (
        .clk, .rst_n(rst_n && !cpu_reset), .ready(cpu_enable && machine_on_r),
        .interrupt_i(1'b0),
        .mem_addr, .mem_read, .mem_write, .mem_data_i, .mem_data_o,
        .io_port(io_port_w), .io_read, .io_write,
        .io_data_i, .io_data_o,
        .commit, .parked(cpu_parked), .halted, .retire(retired),
        .pc_debug(pc), .a_debug(accumulator), .flags_debug(flags)
    );

    logic [4:0] io_port_w;

    mcm70_memory #(.ROM6K_PATH(ROM6K_PATH), .ROMBANK_PATH(ROMBANK_PATH)) mem (
        .clk, .rst_n,
        .addr(mem_addr), .mem_write,
        .data_in(mem_data_o), .data_out(mem_data_i),
        .bank_write, .bank_value(io_data_o[7:4]), .bank(rom_bank),
        .host_write(host_mem_write), .host_addr(host_mem_addr),
        .host_data(host_mem_data), .host_read(host_mem_read),
        .display_col(display)
    );

    // Keyboard
    logic [7:0] kbd_row;
    mcm70_keyboard kbd (
        .clk, .rst_n,
        .read(io_read && io_port_w == 5'd0),
        .col(io_data_o), .row(kbd_row),
        .push(key_push), .code(key_code), .full(key_full), .empty(key_empty)
    );

    // Cassette drives
    logic [7:0] tape_status, tape_data;
    logic       speed_write, data_write, data_read;
    assign speed_write = io_write && io_port_w == 5'd10;
    assign data_write  = io_write && io_port_w == 5'd11;
    assign data_read   = io_read  && io_port_w == 5'd3;

    mcm70_tapes tapes (
        .clk, .rst_n, .selected_device(device_r),
        .speed_write, .speed_value(io_data_o[4:0]),
        .data_write, .data_value(io_data_o), .data_read,
        .status_out(tape_status), .data_out(tape_data),
        .move_tick(retired),
        .tape0_loaded, .tape1_loaded,
        .tape0_host_write, .tape0_host_addr, .tape0_host_data,
        .tape0_host_read,
        .tape1_host_write, .tape1_host_addr, .tape1_host_data,
        .tape1_host_read,
        .tape0_status, .tape1_status, .tape0_head, .tape1_head
    );

    // Printer (MCP-132) port model: device 1 is selected by OUT 9, OUT 11 is
    // the low command byte, OUT 10 commits it. The first status read after
    // selection returns the answer-back code 66, then the ready status 241.
    logic printer_abc;
    logic [7:0] printer_low;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            printer_abc <= 1'b0;
            printer_low <= 8'd0;
            printer_strobe <= 1'b0;
            printer_data <= 8'd0;
        end else begin
            printer_strobe <= 1'b0;
            if (io_write && io_port_w == 5'd9 && io_data_o == 8'h01)
                printer_abc <= 1'b1;
            if (io_write && io_port_w == 5'd11)
                printer_low <= io_data_o;
            if (io_write && io_port_w == 5'd10 && device_r == 8'h01) begin
                printer_strobe <= 1'b1;
                printer_data <= printer_low;
            end
            if (io_read && io_port_w == 5'd2 && device_r == 8'h01)
                printer_abc <= 1'b0;
        end
    end

    // Device select (OUT 9)
    always_ff @(posedge clk) begin
        if (!rst_n) device_r <= 8'h00;
        else if (io_write && io_port_w == 5'd9) device_r <= io_data_o;
    end

    // ROM bank select (OUT 8)
    assign bank_write = io_write && io_port_w == 5'd8;

    // System control (INP 1): A selects the function.
    logic [7:0] sys_in;
    always_comb begin
        sys_in = io_data_o;
        if (io_data_o == 8'd0) sys_in = machine_on_r ? 8'd0 : 8'd2; // BOUNCE
    end
    assign power_off_pulse = io_read && io_port_w == 5'd1 && io_data_o == 8'd2;

    // I/O data multiplexer
    always_comb begin
        io_data_i = 8'h00;
        if (io_read) begin
            case (io_port_w)
                5'd0: io_data_i = kbd_row;
                5'd1: io_data_i = sys_in;
                5'd2: begin
                    if (device_r == 8'h01) io_data_i = printer_abc ? 8'd66 : 8'd241;
                    else if (device_r == 8'hC8 || device_r == 8'hC9) io_data_i = tape_status;
                    else io_data_i = 8'h00;
                end
                5'd3: io_data_i = tape_data;
                default: io_data_i = 8'h00;
            endcase
        end
    end

    // Bus debug mirrors
    assign bus_addr = mem_addr;
    assign bus_data = mem_write ? mem_data_o : mem_data_i;
    assign bus_mem_read = mem_read;
    assign bus_write = mem_write;
    assign bus_io_read = io_read;
    assign bus_io_write = io_write;

    // Instruction/cycle accounting for the panel.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            instruction_count <= 32'd0;
            cycle_count <= 32'd0;
        end else begin
            if (retired) instruction_count <= instruction_count + 32'd1;
            if (commit) cycle_count <= cycle_count + 32'd1;
        end
    end
endmodule
