// Board-side bus interface for intel_8008_native (issue #318, board migration).
//
// Does what the address latches and the 3205 state decoder do on a real 8008
// board: captures the low address byte in T1/T1I and the high address plus
// cycle code in T2, decodes the cycle (memory read, I/O read, I/O write,
// memory write) and puts read data on D0-D7 during T3. The board keeps the
// simple functional view it always had (mem_addr, mem_data_i/o, io_port,
// io_data_i/o), but every transfer now comes from the pin-level top.
//
// The strobes mem_read, mem_write, io_read and io_write are single-clock
// pulses at the end of T3, the point where the CPU samples D0-D7 and commits
// the machine cycle. `commit` is the same pulse without a cycle type. The
// address and data buses stay valid after the pulse until the next T1/T2.
//
// READY (`ready`) is sampled by the CPU at the end of T2 and holds the machine
// in WAIT; it does not stop a cycle that has already reached T3.
module intel_8008_bus #(
    // 0: start at T1 with PC 0 (boards have no INTERRUPT source). 1: leave
    // reset in STOPPED as the silicon does.
    parameter bit BOOT_STOPPED = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ready,
    input  logic        interrupt_i,
    output logic [13:0] mem_addr,
    output logic        mem_read,
    output logic        mem_write,
    input  logic [7:0]  mem_data_i,
    output logic [7:0]  mem_data_o,
    output logic [4:0]  io_port,
    output logic        io_read,
    output logic        io_write,
    input  logic [7:0]  io_data_i,
    output logic [7:0]  io_data_o,
    output logic        commit,
    output logic        parked,    // WAIT or STOPPED: nothing commits until READY or INTERRUPT
    output logic        halted,
    output logic        retire,
    output logic [13:0] pc_debug,
    output logic [7:0]  a_debug,
    output logic [3:0]  flags_debug
);
    localparam logic [2:0] S_T3 = 3'b001, S_T1 = 3'b010, S_T2 = 3'b100,
                           S_T1I = 3'b110;

    logic [7:0] d_i, d_o;
    logic       d_oe, sync;
    logic [2:0] s;
    logic [7:0] lo, hi;     // address latches: T1 byte, T2 byte
    logic [1:0] cc;         // cycle code {D7, D6} from T2
    logic       t3;

    assign t3 = s == S_T3;
    assign parked = s == 3'b000 || s == 3'b011;
    assign commit = t3 && !sync;       // second clock of T3
    assign cc = hi[7:6];
    assign mem_addr = {hi[5:0], lo};
    assign io_port = hi[4:0];
    assign io_data_o = lo;             // the accumulator, sent in T1 of I/O cycles
    assign mem_data_o = d_o;           // PCW data, driven by the CPU in T3

    // PCI 00 and PCR 10 read memory, PCC 01 is I/O (ports 0-7 read, 8-31
    // write), PCW 11 writes memory.
    assign mem_read  = commit && (cc == 2'b00 || cc == 2'b10);
    assign mem_write = commit && cc == 2'b11;
    assign io_read   = commit && cc == 2'b01 && io_port < 5'd8;
    assign io_write  = commit && cc == 2'b01 && io_port >= 5'd8;

    // The board drives D0-D7 only in T3 and only when the CPU does not.
    always_comb begin
        d_i = 8'h00;
        if (t3 && !d_oe) begin
            if (cc == 2'b00 || cc == 2'b10) d_i = mem_data_i;
            else if (cc == 2'b01 && io_port < 5'd8) d_i = io_data_i;
        end
    end

    always_ff @(posedge clk) begin
        if (d_oe && (s == S_T1 || s == S_T1I)) lo <= d_o;
        if (d_oe && s == S_T2) hi <= d_o;
    end

    intel_8008_native #(.BOOT_STOPPED(BOOT_STOPPED)) cpu (
        .clk, .rst_n, .ready, .interrupt_i, .d_i, .d_o, .d_oe, .s, .sync,
        .retire, .halted, .pc_debug, .a_debug, .flags_debug
    );
endmodule
