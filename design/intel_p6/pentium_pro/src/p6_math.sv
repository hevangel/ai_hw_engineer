// Serial x87 assist for D9 E9..ED and the non-pipelined D9 F0..FF
// instructions. Use the Pentium's architectural arithmetic (REF=0).
// The ROB has drained. Import logical ST(i) through the state port and
// export physical slots through the P6 map, including a possible push/pop.
module p6_math (
    input  logic clk, rst_n, start,
    input  logic [4:0] op,
    input  logic [15:0] control, status,
    input  logic [7:0] empty,
    input  logic [79:0] rd,
    output logic [2:0] slot,
    output logic write_slot, done,
    output logic [79:0] wr,
    output logic [15:0] new_status,
    output logic [7:0] new_empty
);
    typedef enum logic [3:0] {IDLE, ENV, LOAD, ISSUE, WAIT_OP, FINISH, SAVE} state_t;
    state_t state;
    logic [2:0] index;
    logic [15:0] tags, word_in;
    logic complete;
    logic [7:0][79:0] regs_out;
    always_comb begin
        for (int i = 0; i < 8; i++) tags[2*i +: 2] = {2{empty[i]}};
        word_in = index == 0 ? control : index == 1 ? status : tags;
    end
    assign slot = state == SAVE ? index : status[13:11] + index;
    assign write_slot = state == SAVE;
    assign wr = regs_out[index];
    assign done = write_slot && index == 7;

    /* verilator lint_off PINCONNECTEMPTY */
    p5_fpu #(.REF(0)) arithmetic (
        .clk, .rst_n, .go(state == ISSUE), .opc({3'b001, 3'b111, op}), .memop(1'b0), .mval('0),
        .done(complete), .ud(), .unsup(), .sval(), .nostore(), .fin(state == FINISH),
        .fip_in('0), .fdp_in('0), .fcs_in('0), .fds_in('0),
        .env_real(1'b0), .env_32(1'b1), .env_rd_idx(index), .env_rd(),
        .env_wr(state == ENV), .env_wdata({16'b0, word_in}),
        .st_idx(index), .st_rd(), .st_wr(state == LOAD), .st_wdata(rd),
        .fsw(new_status), .fcw_out(), .st_out(regs_out), .empty_out(new_empty),
        .x_opc('0), .x_memop(1'b0), .x_mem('0), .x_wait(), .x_ok(), .x_pair(), .x_store(),
        .x_fire(1'b0), .x_xch(1'b0), .x_xi('0), .x_ip('0), .x_xip('0), .x_dp('0), .x_cs('0), .x_ds('0), .idle());
    /* verilator lint_on PINCONNECTEMPTY */

    always_ff @(posedge clk) begin
        case (state)
            IDLE: if (start) begin index <= 0; state <= ENV; end
            ENV: if (index == 2) begin index <= 0; state <= LOAD; end
                 else index <= index + 1;
            LOAD: if (index == 7) state <= ISSUE; else index <= index + 1;
            ISSUE: state <= WAIT_OP;
            WAIT_OP: if (complete) state <= FINISH;
            FINISH: begin index <= 0; state <= SAVE; end
            SAVE: if (done) state <= IDLE; else index <= index + 1;
            default: state <= IDLE;
        endcase
        if (!rst_n) begin state <= IDLE; index <= 0; end
    end
endmodule
