// Memory bus arbitration: time-ordered queue and sort by logical ID.
// Source: US 4,473,880; 172487-001 B-9, 8-4; 210963-001 p.13. J numbers refer to the
// ledger in spec/spec.md. Signals are active high.
//
// The arbitration pins change and are sampled at the falling edge of CLKA, so this block
// runs on that edge. Its other inputs and outputs belong to the rising edge.
//
// Every arbiter on the bus sees the same lines and keeps the same record. A BIU has at
// most one request waiting.
module intel_43204_arbiter (
`ifdef FORMAL
    output logic [1:0]  f_state_o,
    output logic [1:0]  f_mode_o,
    output logic [2:0]  f_bit_no_o,
    output logic [6:0]  f_slots_o,
    output logic [6:0]  f_place_o,
    output logic        f_waiting_o,
`endif
    input  logic        clk,               // rises when CLKA falls
    input  logic        flush_i,           // INIT, or recovery: forget everything

    // Requests of this BIU, one clock each
    input  logic        new_i,             // open a slot by NREQ
    input  logic        load_i,            // retry: two slots exist in every BIU
    input  logic        load_first_i,      // with a request of this BIU in the first
    input  logic        load_second_i,
    output logic        won_o,             // one clock: the request has its grant

    input  logic [5:0]  id_i,
    input  logic        room_i,            // fewer than three grants wait
    input  logic        active_i,          // this module drives, not its spouse

    output logic        nreqout_o,
    output logic        rqout_o,
    input  logic        nreq_i,
    input  logic        rq_i,
    input  logic        cont_i,
    output logic        rq_o,              // the lines as sampled
    output logic        cont_o
);

    localparam logic [1:0] StGap  = 2'd0;  // nothing is asserted; a round may begin
    localparam logic [1:0] StAll  = 2'd1;  // all in the slot ask
    localparam logic [1:0] StSort = 2'd2;  // examining an ID bit
    logic [1:0] state;

    // In a round: asks, holds back, or has lost
    localparam logic [1:0] Lost = 2'd0;
    localparam logic [1:0] Hold = 2'd1;
    localparam logic [1:0] Asks = 2'd2;
    logic [1:0] mode;
    logic [2:0] bit_no;

    logic [6:0] slots;                     // slots open; the oldest is being served
    logic [6:0] place;                     // slot of this BIU's request
    logic       waiting, opened;

    logic one, several, none, close, win;
    assign one     = rq_i && !cont_i;
    assign several = rq_i && cont_i;
    assign none    = !rq_i;
    // A single request in the first clock is the last one of its slot. After a sort at
    // least one request is left.
    assign close   = state == StAll && !several;
    assign win     = state != StGap && one && mode == Asks;

    logic [6:0] slots_left;
    assign slots_left = slots - {6'd0, close};

    logic asks_next, opens_next;
    logic my_turn;
    assign my_turn = waiting && place == 7'd0;
    always_comb begin
        asks_next = 1'b0;
        unique case (state)
            StGap: asks_next = my_turn && slots != 7'd0 && room_i;
            StAll, StSort:
                // The most significant bit comes first. A 0 goes on asking.
                asks_next = (several ? mode == Asks : none && mode == Hold)
                          && !close && !id_i[bit_no];
            default: ;
        endcase
        opens_next = new_i;
        if (flush_i) {asks_next, opens_next} = 2'b00;
    end

    // Only the active module of a married pair asserts its lines, but both keep the
    // state of the request.
    always_ff @(posedge clk) begin
        nreqout_o <= opens_next && active_i;
        rqout_o   <= asks_next && active_i;
        opened    <= opens_next;
        rq_o      <= rq_i && !flush_i;
        cont_o    <= cont_i;
        won_o     <= win && !flush_i;

        unique case (state)
            StGap: begin
                bit_no <= 3'd5;
                mode   <= my_turn ? Asks : Lost;
                if (slots != 7'd0 && room_i) state <= StAll;
            end
            StAll, StSort: begin
                if (one || close) begin
                    state <= StGap;
                end else begin
                    state  <= StSort;
                    bit_no <= bit_no - 3'd1;
                    // ASSUMPTION: J13. Bit 0 is examined too.
                    if (several ? mode == Asks : mode == Hold) mode <= id_i[bit_no] ? Hold : Asks;
                    else if (several && mode == Hold) mode <= Lost;
                end
            end
            default: state <= StGap;
        endcase

        slots <= slots_left + {6'd0, nreq_i};
        if (close && waiting) place <= place - 7'd1;
        if (win) waiting <= 1'b0;
        if (opened && nreq_i) begin
            waiting <= 1'b1;
            place   <= slots_left;
        end
        if (load_i) begin
            slots   <= 7'd2;
            waiting <= load_first_i || load_second_i;
            place   <= load_first_i ? 7'd0 : 7'd1;
        end
        if (flush_i) begin
            state   <= StGap;
            slots   <= 7'd0;
            waiting <= 1'b0;
        end
    end

`ifdef FORMAL
    assign f_state_o   = state;
    assign f_mode_o    = mode;
    assign f_bit_no_o  = bit_no;
    assign f_slots_o   = slots;
    assign f_place_o   = place;
    assign f_waiting_o = waiting;
`endif

endmodule
