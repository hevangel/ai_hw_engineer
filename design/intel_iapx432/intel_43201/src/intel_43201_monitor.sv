// iAPX 43201 processor bus monitor. The 43201 only listens to ACD, PRQ and ICS. This block
// follows the accesses of the 43202, takes the instruction data and notices messages.
// Sources: 171873-001 Figure 11, Tables 1 and 2, pp.14, 19, 20; 43202 spec/spec.md,
// section 6.4. One clock here is one bus state, as in intel_43202_bus.
module intel_43201_monitor (
`ifdef FORMAL
    output logic [2:0]  f_state_o,
    output logic [3:0]  f_left_o,
    output logic        f_level_o,
    output logic        f_high_o,
    output logic [7:0]  f_spec_o,
    output logic [2:0]  f_quiet_o,
`endif
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,           // CLR/

    // Pins
    input  logic [15:0] acd_i,
    input  logic        prq_i,
    input  logic        ics_i,

    // Instruction data, as intel_43201_fetch takes it. A cancelled read gives no answer.
    output logic        ins_valid_o,
    output logic [31:0] ins_data_o,        // first byte in bits 7:0
    output logic [2:0]  ins_bytes_o,       // 1, 2 or 4; longer reads are not used
    output logic        ins_error_o,

    // A message is waiting. taken_i goes before the read of interconnect register 2.
    output logic        message_o,
    input  logic        taken_i
);

    localparam logic [2:0] StIdle   = 3'd0; // Ti or T1
    localparam logic [2:0] StSecond = 3'd1; // T2
    localparam logic [2:0] StSkip   = 3'd2; // Ti or T1 after a cancelled T2
    localparam logic [2:0] StData   = 3'd3; // T3 or Tw
    localparam logic [2:0] StEnd    = 3'd4; // Tv or Tvo

    logic [2:0]  state_q;
    logic [7:0]  spec_q;
    logic [3:0]  left_q;                    // transfers after this one
    logic        high_q;                    // instruction data: the second word comes next
    logic [31:0] data_q;
    logic        level_q, message_q;        // ICS when it last spoke of messages
    logic [2:0]  quiet_q;                   // clocks after CLR/ in which ICS says nothing

    logic        first, speaks, unused;
    assign unused = spec_q[5];
    assign first  = prq_i && state_q != StSecond && state_q != StData;
    assign speaks = (state_q == StIdle || state_q == StSecond) && quiet_q == 3'd0;

`ifdef FORMAL
    assign f_state_o = state_q;
    assign f_left_o  = left_q;
    assign f_level_o = level_q;
    assign f_high_o  = high_q;
    assign f_spec_o  = spec_q;
    assign f_quiet_o = quiet_q;
`endif

    // Memory, read, modifier "instruction segment"
    assign ins_valid_o = state_q == StEnd && !spec_q[7] && !spec_q[6] && spec_q[1:0] == 2'b00;
    assign ins_error_o = ics_i;
    assign ins_data_o  = data_q;
    assign ins_bytes_o = spec_q[4:2] == 3'd0 ? 3'd1 : spec_q[4:2] == 3'd1 ? 3'd2 : 3'd4;
    assign message_o   = message_q;

    always_ff @(posedge clk) begin
        unique case (state_q)
            StSecond: state_q <= prq_i ? StSkip : StData;
            StData: if (ics_i) begin
                if (!high_q) data_q <= {16'h0000, spec_q[4:2] == 3'd0 ? 8'h00 : acd_i[15:8], acd_i[7:0]};
                else         data_q[31:16] <= acd_i;
                high_q <= 1'b1;
                left_q <= left_q - 4'd1;
                if (left_q == 4'd0) state_q <= StEnd;
            end
            default: state_q <= StIdle;
        endcase
        if (first) begin
            state_q <= StSecond;
            spec_q  <= acd_i[15:8];
            high_q  <= 1'b0;
            unique case (acd_i[12:10])
                3'd0:    left_q <= 4'd0;
                3'd6:    left_q <= 4'd7;
                3'd7:    left_q <= 4'd15;
                default: left_q <= {1'b0, acd_i[12:10]} - 4'd1;
            endcase
        end

        // A second message shows only after ICS was high (171873-001 p.14).
        if (taken_i) message_q <= 1'b0;
        if (speaks) begin
            level_q <= ics_i;
            if (level_q && !ics_i) message_q <= 1'b1;
        end
        if (quiet_q != 3'd0) quiet_q <= quiet_q - 3'd1;

        if (!rst_n || clear_i) begin
            state_q   <= StIdle;
            level_q   <= 1'b1;
            message_q <= 1'b0;
            quiet_q   <= rst_n ? 3'd5 : 3'd0;
        end
    end

endmodule
