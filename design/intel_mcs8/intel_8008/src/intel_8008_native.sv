// Intel 8008 pin-level top (issue #318 P1). Shares the ISA, datapath and
// address ring of intel_8008 and adds the multiplexed 8-bit bus, the S0-S2
// state outputs, SYNC, READY wait states, the T1I interrupt cycle and the
// STOPPED state. See spec/spec.md "Native pin-level interface".
//
// Clock abstraction: `clk` is one phase of the two-phase clock. Every 8008
// state (T1, T1I, T2, WAIT, T3, T4, T5, STOPPED) lasts two `clk` periods
// (phase 0 then phase 1); SYNC is high in phase 0. READY, INTERRUPT and the
// D0-D7 input are sampled at the clk edge that ends phase 1. phi1/phi2
// non-overlap, rise times and the internal dynamic memories are not modeled.
//
// The functional core is committed exactly once per machine cycle, at the end
// of T3, with the bus byte as its memory or I/O data. T4/T5 only delay the
// next cycle, so the architectural state is identical to the functional core.
module intel_8008_native #(
    // 1: leave reset in STOPPED, as the silicon does. An INTERRUPT with a
    // jammed instruction starts execution. 0: start at T1 with PC 0.
    parameter bit BOOT_STOPPED = 1'b1
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ready,      // active high: memory ready
    input  logic        interrupt_i, // active high
    input  logic [7:0]  d_i,        // D0-D7 as seen by the CPU
    output logic [7:0]  d_o,        // D0-D7 driven by the CPU
    output logic        d_oe,       // 1: CPU drives D0-D7
    output logic [2:0]  s,          // {S2, S1, S0}
    output logic        sync,
    output logic        retire,
    output logic        halted,
    output logic [13:0] pc_debug,
    output logic [7:0]  a_debug,
    output logic [3:0]  flags_debug
);
    // S2 S1 S0 codes (manual, State Control Coding).
    localparam logic [2:0] S_WAIT = 3'b000, S_T3 = 3'b001, S_T1 = 3'b010,
                           S_STOP = 3'b011, S_T2 = 3'b100, S_T4 = 3'b101,
                           S_T1I = 3'b110, S_T5 = 3'b111;

    logic [2:0] ts;         // current state, encoded as its S2 S1 S0 output
    logic       phase;      // 0 first clock of the state, 1 second
    logic       int_cyc;    // this instruction fetch is a T1I jam cycle
    logic [1:0] ex_left;    // T4/T5 states still to run after T3

    logic [13:0] mem_addr;
    logic [7:0]  mem_data_o, io_data_o;
    logic [4:0]  io_port;
    logic [1:0]  cyc_type, exec_n;
    logic        next_pci, next_halt;
    logic        core_ready, state_end;

    assign state_end = phase;
    assign core_ready = ts == S_T3 && phase;

    // The core's separate strobes are replaced by the S0-S2 / D-bus protocol.
    /* verilator lint_off PINCONNECTEMPTY */
    intel_8008 core (
        .clk(clk), .rst_n(rst_n), .ready(core_ready),
        .mem_addr(mem_addr), .mem_read(), .mem_write(),
        .mem_data_i(d_i), .mem_data_o(mem_data_o),
        .io_port(io_port), .io_read(), .io_write(),
        .io_data_i(d_i), .io_data_o(io_data_o),
        .interrupt_i(int_cyc), .interrupt_opcode(d_i),
        .halted(halted), .retire(retire), .pc_debug(pc_debug),
        .a_debug(a_debug), .flags_debug(flags_debug),
        .cyc_type(cyc_type), .exec_n(exec_n),
        .next_pci(next_pci), .next_halt(next_halt)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign s = ts;
    assign sync = !phase;

    // Cycle control bits sent in T2 as {D7, D6}: PCI 00, PCR D6=0 D7=1,
    // PCC D6=1 D7=0, PCW 11 (manual column order "D6 D7").
    logic [1:0] cc;
    always_comb begin
        case (cyc_type)
            2'd0: cc = 2'b00;
            2'd1: cc = 2'b10;
            2'd2: cc = 2'b01;
            default: cc = 2'b11;
        endcase
    end

    always_comb begin
        d_o = 8'h00;
        d_oe = 1'b0;
        case (ts)
            S_T1, S_T1I: begin
                d_oe = 1'b1;
                d_o = cyc_type == 2'd2 ? io_data_o : mem_addr[7:0];
            end
            S_T2: begin
                d_oe = 1'b1;
                d_o = cyc_type == 2'd2 ? {cc, 1'b0, io_port} : {cc, mem_addr[13:8]};
            end
            S_T3: if (cyc_type == 2'd3) begin
                d_oe = 1'b1;
                d_o = mem_data_o;
            end
            default: ;
        endcase
    end

    // Start of the next machine cycle: T1I when INTERRUPT is present and the
    // next cycle is an instruction fetch, otherwise T1.
    logic start_int;
    assign start_int = interrupt_i && next_pci;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ts <= BOOT_STOPPED ? S_STOP : S_T1;
            phase <= 1'b0;
            int_cyc <= 1'b0;
            ex_left <= 2'd0;
        end else begin
            phase <= ~phase;
            if (state_end) begin
                case (ts)
                    S_T1, S_T1I: ts <= S_T2;
                    S_T2, S_WAIT: ts <= ready ? S_T3 : S_WAIT;
                    S_T3: begin
                        int_cyc <= 1'b0;
                        ex_left <= exec_n;
                        if (next_halt) begin
                            ts <= S_STOP;
                        end else if (exec_n != 2'd0) begin
                            ts <= S_T4;
                        end else begin
                            ts <= start_int ? S_T1I : S_T1;
                            int_cyc <= start_int;
                        end
                    end
                    S_T4: begin
                        if (ex_left == 2'd2) begin
                            ts <= S_T5;
                        end else begin
                            ts <= start_int ? S_T1I : S_T1;
                            int_cyc <= start_int;
                        end
                    end
                    S_T5: begin
                        ts <= start_int ? S_T1I : S_T1;
                        int_cyc <= start_int;
                    end
                    default: begin // STOPPED
                        if (interrupt_i) begin
                            ts <= S_T1I;
                            int_cyc <= 1'b1;
                        end
                    end
                endcase
            end
        end
    end
endmodule
