// Breakpoints and single step of the K6. Accesses are compared in stage 1 of the
// load and store units with their linear addresses; what they met goes with the
// operation through the scheduler and counts when it retires.
module k6_debug
    import k6_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic [3:0][31:0] dr,
    input  logic [31:0]      dr7,
    input  logic             de,                // CR4.DE: I/O breakpoints
    input  logic             tf, rf,
    // Loads (0) and stores (1) of the program
    input  acc_t [1:0]       acc,
    output logic [1:0][3:0]  met,
    // The next instruction
    input  logic [31:0]      pc,                // linear
    input  logic             go,                // the decoders give one away
    output logic             code_bp,
    // Retirement
    input  logic             commit, exc_v, done,       // done: an instruction or iteration is complete
    input  logic [3:0]       commit_met,
    // Writes of SR_EVT and EFLAGS
    input  logic             taken,             // the trap is raised
    input  logic             no_step,           // INT n and the like
    input  logic             smi, rsm, drop,    // the trap waits until the end of SMM, or is dropped then
    output logic             trap,
    output logic [31:0]      rdata,             // for DR6
    output logic             serial             // one instruction at a time
);
    logic [3:0]      on;                        // enabled
    logic [3:0][1:0] rw, len;
    logic [3:0]      here, seen, sum;
    logic            stepping;                  // the instruction began with TF = 1
    logic [4:0]      wait_q, held;              // single step, breakpoints
    always_comb begin
        for (int i = 0; i < 4; i++) begin
            on[i]            = dr7[2 * i +: 2] != 2'b00;
            {len[i], rw[i]}  = dr7[16 + 4 * i +: 4];
            here[i]          = rw[i] == 2'b00 && pc == dr[i];
        end
        for (int p = 0; p < 2; p++)
            for (int i = 0; i < 4; i++) begin
                logic [2:0]  span;              // bytes of the breakpoint and of the access, less one
                logic [2:0]  size;
                logic [31:0] b;
                span = {1'b0, len[i][1], len[i] != 2'b00};
                size = 3'((4'd1 << acc[p].sz) - 4'd1);
                b    = dr[i] & ~32'(span);
                met[p][i] = acc[p].v && b - acc[p].a <= 32'(size) || acc[p].v && acc[p].a - b <= 32'(span);
                if (acc[p].io) met[p][i] = met[p][i] && rw[i] == 2'b10 && de;
                else met[p][i] = met[p][i] && (rw[i] == 2'b11 || (rw[i] == 2'b01 && p == 1));
            end
    end
    assign code_bp = (here & on) != 4'd0 && !rf;
    assign serial  = tf || stepping || on != 4'd0;     // stepping: POPF and IRET may clear TF
    assign sum     = seen | (commit ? commit_met : 4'd0);
    assign trap    = wait_q != 5'd0;
    // Bits of DR6: of the trap that waits, or of the execution breakpoint that was raised
    assign rdata   = trap ? {17'd0, wait_q[4], 10'd0, wait_q[3:0]} : {28'd0, here};

    always_ff @(posedge clk) begin
        seen   <= sum;
        if (go) stepping <= tf;
        if (done) begin
            if ((sum & on) != 4'd0 || stepping) wait_q[3:0] <= wait_q[3:0] | sum;
            if (stepping) wait_q[4] <= 1'b1;
            {seen, stepping} <= '0;
        end
        if (no_step) stepping <= 1'b0;
        if (exc_v) {seen, stepping} <= '0;
        if (taken) wait_q <= '0;
        if (smi) begin
            held   <= wait_q;
            wait_q <= '0;
        end
        if (rsm) wait_q <= drop ? '0 : held;
        if (!rst_n) {wait_q, held, seen, stepping} <= '0;
    end
endmodule
