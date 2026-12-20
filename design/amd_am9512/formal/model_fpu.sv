// Transport-only abstraction of the Am9512 FPU used by the formal proof.
// The numerical result and status are unconstrained; the model only supplies
// the start/done handshake so the stack, status and bus transport can be
// proved independently of the arithmetic datapath.
module amd_am9512_fpu #(
    parameter int MANT_W = 24,
    parameter int EXP_W = 8,
    parameter int BIAS = 127
) (
    input  logic clk_i,
    input  logic reset_i,
    input  logic start_i,
    input  logic [1:0] op_i,
    input  logic [MANT_W+EXP_W-1:0] a_i,
    input  logic [MANT_W+EXP_W-1:0] b_i,
    output logic done_o,
    output logic busy_o,
    output logic [MANT_W+EXP_W-1:0] result_o,
    output logic [4:0] status_o
);
    localparam int WORD_W = MANT_W + EXP_W;
    (* anyseq *) logic [WORD_W-1:0] value;
    (* anyseq *) logic [4:0] flags;
    (* anyseq *) logic complete;
    logic running;

    assign result_o = value;
    assign status_o = flags;
    assign busy_o = running;
    assign done_o = running && complete;

    always_ff @(posedge clk_i) begin
        if (reset_i || done_o)
            running <= 1'b0;
        else if (start_i)
            running <= 1'b1;
    end
endmodule
