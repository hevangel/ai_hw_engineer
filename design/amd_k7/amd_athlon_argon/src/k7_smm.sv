// System management mode (specification 8.16): the mode, its base, and what an SMI# finds about the last port instruction.
module k7_smm
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  sr_t         ri,
    output logic [31:0] rd,                     // 0 if the register is not here
    input  logic        we,
    input  sr_t         wi,
    input  logic [31:0] wd,
    input  logic        ret_end, xc_v,          // an instruction or an element of a string is complete; an exception or event begins
    input  exc_t        xc,
    input  logic [31:0] now, cx, si, di,        // EIP of the instruction in flight; registers in front of it
    input  logic        was_halted,             // the last event ended Halt
    output logic        smm, again, drop        // `again`: return to Halt; `drop`: the port instruction is repeated
);
    logic        io_now, io_last;               // the instruction in flight, the last complete one, has used a port
    logic [31:0] base, what, eip, cx_, si_, di_;
    logic        port, mode;
    assign port  = we && wi[6:3] == S_IOT[6:3];
    assign mode  = we && wi == S_SMM;
    assign again = mode && wd[1];
    assign drop  = mode && wd[2];
    always_comb begin
        unique case (ri)
            S_SMM:    rd = 32'(smm);
            S_SMBASE: rd = base;
            S_SMST:   rd = {15'd0, was_halted, 16'd0};
            S_IOD:    rd = io_last ? what : '0;
            S_IOEIP:  rd = eip;
            S_IOCX:   rd = cx_;
            S_IOSI:   rd = si_;
            S_IODI:   rd = di_;
            default:  rd = '0;
        endcase
    end
    always_ff @(posedge clk) begin
        if (mode) smm <= wd[0];
        if (we && wi == S_SMBASE) base <= wd;
        // The number of the register tells the kind: 0 read, 1 string, 2 REP
        if (port) begin what <= {wd[15:0], 12'd0, wi[2:1], 1'b1, wi[0]}; eip <= now; cx_ <= cx; si_ <= si; di_ <= di; end
        if (ret_end) begin io_last <= io_now || port; io_now <= 1'b0; end
        else if (port) io_now <= 1'b1;
        if (xc_v) begin io_now <= 1'b0; if (xc != X_SMI) io_last <= 1'b0; end
        if (!rst_n) begin smm <= 1'b0; io_now <= 1'b0; io_last <= 1'b0; base <= 32'h0003_0000; end
    end
endmodule
