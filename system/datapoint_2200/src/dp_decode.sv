// Processor board (drawing 03-1-01-0019), instruction decoding.
//
// Pure decode of the instruction register, qualified by `enable` exactly as
// the 7442 decoders Z6/Z24/Z43 are. Undefined operation codes are not trapped:
// they do whatever these gates do.
module dp_decode (
    input  logic [7:0] ir,
    input  logic       enable,        // DECODE ENABLE
    input  logic       flag,          // flag selected by ir[4:3]
    output logic       halt,          // 000, 001, 377
    output logic       load_imm,      // 0d6
    output logic       imm_byte,      // 0d6 or 0a4: operand follows the instruction
    output logic       alu,           // 2as or 0a4
    output logic       load_reg,      // 3ds
    output logic       shift,         // 0x2
    output logic       shift_right,
    output logic       call_jump,     // 1xx even
    output logic       io,            // 1xx odd
    output logic       io_input,      // INPUT: 101
    output logic       ret,           // 0x3, 0x7
    output logic       one_word,      // no byte follows the instruction
    output logic       reg_op,        // the operand bus carries a register or memory byte
    output logic [7:0] rd,            // source select 0-7 = A B C D E H L M
    output logic [7:0] wr,            // destination select
    output logic       do_jump_call,
    output logic       do_call,
    output logic       do_return
);
    logic op0, op1, op2, op3, match;

    assign op0 = enable && (ir[7:6] == 2'd0);
    assign op1 = enable && (ir[7:6] == 2'd1);
    assign op2 = enable && (ir[7:6] == 2'd2);
    assign op3 = enable && (ir[7:6] == 2'd3);

    assign halt        = enable && ((ir == 8'o377) || (ir[7:1] == 7'd0));
    assign load_imm    = op0 && (ir[2:0] == 3'd6);
    assign alu         = op2 || (op0 && (ir[2:0] == 3'd4));
    assign imm_byte    = op0 && (ir[2:0] == 3'd6 || ir[2:0] == 3'd4);
    assign load_reg    = op3;
    assign shift       = op0 && (ir[2:0] == 3'd2);
    assign shift_right = shift && ir[3];
    assign call_jump   = op1 && !ir[0];
    assign io          = op1 && ir[0];
    assign io_input    = io && (ir[5:4] == 2'd0);
    assign ret         = op0 && (ir[1:0] == 2'd3);
    assign one_word    = op2 || op3 || io || shift;
    assign reg_op      = op2 || op3 || load_imm;

    always_comb begin
        rd = 8'd0;
        wr = 8'd0;
        // The source decoder also runs in the 0xx group, where only its M
        // output has an effect (a memory read that nothing uses).
        if (op2 || op3) rd[ir[2:0]] = 1'b1;
        else if (op0 && ir[2:0] == 3'd7) rd[7] = 1'b1;
        if (op3 || load_imm) wr[ir[5:3]] = 1'b1;
    end

    // ir[2]: unconditional; otherwise ir[5] is the wanted flag value.
    assign match        = ir[2] || (flag == ir[5]);
    assign do_jump_call = call_jump && match;
    assign do_call      = do_jump_call && ir[1];
    assign do_return    = ret && match;

`ifdef FORMAL
    always_comb begin
        assert ($onehot0(rd));
        assert ($onehot0(wr));
        assert (!(do_jump_call && do_return));
        assert (enable || !(halt || alu || load_reg || shift || call_jump || io || ret));
        assert (!(imm_byte && one_word));
    end
`endif
endmodule
