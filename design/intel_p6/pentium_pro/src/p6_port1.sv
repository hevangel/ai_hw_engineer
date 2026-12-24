// Port 1: simple ALU and the jump unit. The jump unit compares the outcome
// with the prediction that came with the branch and sends the right address
// to the fetch unit in the same clock.
//
// X_JCC:  imm is the target; ptaken and next tell the prediction.
// X_JMP:  a direct jump, always right.
// X_JIND: `a` is the target, imm the predicted one.
module p6_port1
    import p6_pkg::*;
(
    input  logic clk, rst_n,
    output logic ready,
    input  iss_t iss,
    output wb_t  wb,
    output logic [31:0] target                   // with wb.bad: where to go on
);
    iss_t e;
    logic [DW-1:0] ad; logic [5:0] af;
    p6_alu #(.FULL(0)) u_alu (.op(e.u.op), .sz(e.u.d.sz), .a(e.a), .b(e.b), .f(e.f), .imm(e.u.imm), .d(ad), .fo(af));
    assign ready = 1;
    always_comb begin
        wb = '0; wb.v = e.v; wb.tag = e.tag; wb.d = ad; wb.f = af; target = 0;
        casez (e.u.op)
            7'b100????: begin
                wb.taken = cond(e.u.op[3:0], e.f);
                wb.bad = wb.taken != e.u.ptaken;
                target = wb.taken ? e.u.imm : e.u.next;
            end
            X_JMP: wb.taken = 1;
            X_JIND: begin
                wb.taken = 1; target = e.a[31:0];
                wb.bad = e.a[31:0] != e.u.imm;
            end
            default: ;
        endcase
    end
    // In the clock of a clear the reservation station sends nothing
    always_ff @(posedge clk) begin
        e <= iss;
        if (!rst_n) e.v <= 0;
    end
endmodule
