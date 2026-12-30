// iAPX 43202 processor bus master: carries out one access after the other on ACD, PRQ and
// ICS. Sources: 171873-001 Figures 11 to 17, Tables 1 to 5, pp.19 to 22; spec/spec.md,
// section 6.4. B numbers refer to the ledger there.
//
// One clock here is one bus state, from one falling edge of CLKA to the next. ACD and PRQ
// change at that edge and ACD is sampled there. ICS and BOUT belong to the rising edge in
// the middle, so bout_mid_o never depends on ics_i.
module intel_43202_bus (
`ifdef FORMAL
    output logic [2:0]  f_state_o,
    output logic [2:0]  f_left_o,
    output logic        f_over_o,
    output logic [2:0]  f_word_o,
    output logic [7:0]  f_spec_o,
    output logic [23:0] f_addr_o,
`endif
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,           // CLR/: drop everything (B32)

    // Requests. Each accepted one ends with one response, or with clear_i.
    input  logic        req_valid_i,
    output logic        req_ready_o,
    input  logic        req_other_i,       // interconnect register, not memory
    input  logic        req_write_i,
    input  logic        req_rmw_i,         // half of a read-modify-write
    input  logic [2:0]  req_length_i,      // 0 to 5: 1, 2, 4, 6, 8, 10 bytes. Not 6 or 7
    input  logic [1:0]  req_modifier_i,
    input  logic [23:0] req_addr_i,
    input  logic [79:0] req_data_i,        // first byte in bits 7:0
    input  logic        cancel_i,          // in the first state of an access: cancel it

    output logic        rsp_valid_o,
    output logic        rsp_error_o,       // bus error
    output logic        rsp_cancelled_o,   // cancelled, or not started after a bus error
    output logic [79:0] rsp_data_o,
    output logic        locked_o,          // between the halves of a read-modify-write

    // Pins
    input  logic [15:0] acd_i,
    output logic [15:0] acd_o,
    output logic        acd_oe_o,
    output logic        prq_o,
    input  logic        ics_i,
    output logic        bout_mid_o         // BOUT from the middle of this state on
);

    localparam logic [2:0] StIdle   = 3'd0; // Ti
    localparam logic [2:0] StFirst  = 3'd1; // T1 or Tvo: specification, address 7:0
    localparam logic [2:0] StSecond = 3'd2; // T2: address 23:8
    localparam logic [2:0] StCancel = 3'd3; // T2 of a cancelled access
    localparam logic [2:0] StData   = 3'd4; // T3 if ICS is high, else Tw
    localparam logic [2:0] StEnd    = 3'd5; // Tv

    logic [2:0]  state_q;
    logic        over_q;                    // this first state is also the end of a write
    logic [7:0]  spec_q;
    logic [23:0] addr_q;
    logic [79:0] data_q;                    // word n in bits 16n+15:16n
    logic [2:0]  word_q, left_q;            // transfers done, and still to come after this one
    logic        locked_q;

    logic        write, rmw, single;
    logic        last;                      // the last transfer happens now
    logic        accept, cancel;

    assign write  = spec_q[6];
    assign rmw    = spec_q[5];
    assign single = spec_q[4:2] == 3'd0;
    assign last   = state_q == StData && ics_i && left_q == 3'd0;

`ifdef FORMAL
    assign f_state_o = state_q;
    assign f_left_o  = left_q;
    assign f_over_o  = over_q;
    assign f_word_o  = word_q;
    assign f_spec_o  = spec_q;
    assign f_addr_o  = addr_q;
`endif

    // A new access starts in Ti, or overlaps the end of a write. Nothing but the write may
    // follow the read of a read-modify-write.
    always_comb begin
        if (!rst_n || clear_i)      req_ready_o = 1'b0;
        else if (state_q == StIdle) req_ready_o = !locked_q || (req_rmw_i && req_write_i);
        else                        req_ready_o = last && write;
    end
    assign accept = req_valid_i && req_ready_o;

    // After a bus error the overlapped access must not take place. The write of a
    // read-modify-write is never cancelled, because that would leave the memory locked.
    assign cancel = (cancel_i || (over_q && ics_i)) && !(rmw && write);

    assign rsp_cancelled_o = state_q == StCancel;
    assign rsp_valid_o     = state_q == StEnd || state_q == StCancel || (state_q == StFirst && over_q);
    assign rsp_error_o     = ics_i && !rsp_cancelled_o;
    assign rsp_data_o      = data_q;
    assign locked_o        = locked_q;

    assign prq_o    = state_q == StFirst || state_q == StCancel;
    assign acd_oe_o = state_q == StFirst || state_q == StSecond || state_q == StCancel
                    || (state_q == StData && write);
    always_comb begin
        unique case (state_q)
            StFirst:  acd_o = {spec_q, addr_q[7:0]};
            StSecond: acd_o = addr_q[23:8];
            StData:   acd_o = {single ? 8'h00 : data_q[{word_q, 4'd8} +: 8], data_q[{word_q, 4'd0} +: 8]};
            default:  acd_o = 16'h0000;
        endcase
    end
    // Table 4. In Ti it rises before a first state.
    assign bout_mid_o = state_q == StIdle ? accept : acd_oe_o;

    always_ff @(posedge clk) begin
        unique case (state_q)
            StFirst: begin
                state_q <= cancel ? StCancel : StSecond;
                over_q  <= 1'b0;
            end
            StSecond: state_q <= StData;
            StData: begin
                if (ics_i) begin
                    word_q <= word_q + 3'd1;
                    left_q <= left_q - 3'd1;
                    if (!write) data_q[{word_q, 4'd0} +: 16] <= {single ? 8'h00 : acd_i[15:8], acd_i[7:0]};
                end
                if (last) state_q <= StEnd;
            end
            default: state_q <= StIdle;
        endcase

        if (accept) begin
            state_q <= StFirst;
            over_q  <= state_q == StData;
            spec_q  <= {req_other_i, req_write_i, req_rmw_i, req_length_i, req_modifier_i};
            addr_q  <= req_addr_i;
            data_q  <= req_write_i ? req_data_i : 80'd0;
            word_q  <= 3'd0;
            left_q  <= req_length_i == 3'd0 ? 3'd0 : req_length_i - 3'd1;
        end

        // Locked from the read's good end to the last transfer of the write
        if (last && write && rmw) locked_q <= 1'b0;
        if (state_q == StEnd && !write && rmw && !ics_i) locked_q <= 1'b1;

        if (!rst_n || clear_i) begin
            state_q  <= StIdle;
            over_q   <= 1'b0;
            locked_q <= 1'b0;
        end
    end

endmodule
