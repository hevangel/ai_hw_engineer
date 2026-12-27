// One error report line (BERL, or MERL on a BIU): sender with arbitration and
// receiver for a duplicated line. Nothing here is specific to the MCU.
// Source: 172487-001 pp.7-1, 7-2, 7-5 to 7-9; US 4,438,494. Signals are active high:
// 1 is a low level on the pin.
//
// Message: 1, 0, sequence, type (4), bus ID (3), module ID (6), even parity.
module intel_43205_report_line (
    input  logic       clk,
    input  logic       init_i,

    input  logic [1:0] line_i,             // the two copies, including this node's bits
    output logic       line_o,

    // A send request starts in the next clock, or is dropped if can_send_o is 0.
    input  logic       send_i,
    input  logic       seq_i,
    input  logic [3:0] type_i,
    input  logic [2:0] bus_i,
    input  logic [5:0] module_i,
    output logic       can_send_o,

    output logic       start_o,            // both start bits have been seen
    output logic       done_o,             // a good message ends in this clock
    output logic       bad_o,              // a message ends, and no copy is good
    output logic       seq_o,
    output logic [3:0] type_o,
    output logic [2:0] bus_o,
    output logic [5:0] module_o
);

    localparam logic [1:0] StIdle  = 2'd0;
    localparam logic [1:0] StOne   = 2'd1; // first start bit seen
    localparam logic [1:0] StMsg   = 2'd2;
    localparam logic [1:0] StStuck = 2'd3; // no 0 after the 1: not a message

    // Receivers, one for each copy (p.7-1).
    // ASSUMPTION: K39. A failed copy is ignored while the other one is good.
    logic [1:0]  st [2];
    logic [3:0]  count [2];
    logic [13:0] shift [2];
    logic [1:0]  in_msg, starting, last, good, blocked;
    always_comb begin
        for (int i = 0; i < 2; i++) begin
            in_msg[i]   = st[i] == StMsg;
            starting[i] = st[i] == StOne && !line_i[i];
            last[i]     = in_msg[i] && count[i] == 4'd14;
            // Even parity over all 17 bits; the start bits hold a single one.
            good[i]     = last[i] && (^shift[i] ^ line_i[i]);
            blocked[i]  = in_msg[i] || st[i] == StOne || (st[i] == StIdle && line_i[i]);
        end
    end
    always_ff @(posedge clk) begin
        for (int i = 0; i < 2; i++) begin
            unique case (st[i])
                StIdle:  if (line_i[i]) st[i] <= StOne;
                StOne:   st[i] <= line_i[i] ? StStuck : StMsg;
                StMsg:   if (last[i]) st[i] <= StIdle;
                StStuck: if (!line_i[i]) st[i] <= StIdle;
            endcase
            count[i] <= in_msg[i] ? count[i] + 4'd1 : 4'd0;
            shift[i] <= {shift[i][12:0], line_i[i]};
            // A good message on one copy brings a disturbed one back into step. A level
            // left over there is not a start bit.
            if (done_o && !last[i]) st[i] <= line_i[i] ? StStuck : StIdle;
            if (init_i) st[i] <= StIdle;
        end
    end

    assign start_o = |starting && in_msg == 2'b00 && !init_i;
    assign done_o  = |good && !init_i;
    assign bad_o   = |last && good == 2'b00 && (in_msg & ~last) == 2'b00 && !init_i;
    assign {seq_o, type_o, bus_o, module_o} = (good[0] || !good[1]) ? shift[0] : shift[1];

    // Sender. It stops when it sends 0 and reads 1: a higher report is on the line.
    // ASSUMPTION: K53. Both copies in the message must read 1, so that noise on one
    // does not silence every sender. If a copy dies at 0 while different reports
    // compete, the loser does not stop and the message can end with bad parity.
    logic [16:0] out;
    logic        sending;
    assign line_o     = sending && out[16];
    assign can_send_o = !sending && blocked == 2'b00;
    always_ff @(posedge clk) begin
        out <= {out[15:0], 1'b0};
        if (sending && (out == 17'd0 || (in_msg != 2'b00 && !out[16]
                                         && (line_i | ~in_msg) == 2'b11))) sending <= 1'b0;
        if (send_i && can_send_o) begin
            sending <= 1'b1;
            out     <= {2'b10, seq_i, type_i, bus_i, module_i,
                        !(^{seq_i, type_i, bus_i, module_i})};
        end
        if (init_i) sending <= 1'b0;
    end

endmodule
