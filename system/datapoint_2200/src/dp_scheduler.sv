// Decoder board (drawing 03-1-01-0017), clock scheduler.
//
// One `clk` period is one PHASE CLOCK period (9.84 MHz / 2 = 4.92 MHz, 203 ns).
// Z16 divides it into phases T0-T3 (one register/memory bit time, 813 ns);
// decade counter Z2 numbers ten bit times, steps 0-9, per 8.13 us memory word.
// Outputs are the level each strobe has during the current phase; registers
// that the TTL clocks on a strobe edge update at the end of that phase.
module dp_scheduler (
    input  logic       clk,
    input  logic       rst_n,
    output logic [3:0] step,
    output logic [1:0] phase,
    output logic       div64,      // steps 8 and 9: no memory bit clocks
    output logic       phi_reg,    // register bit clock, T0 of steps 1-8
    output logic       phi_out,    // 1405 output clock, T1 of steps 0-7
    output logic       phi_in,     // 1405 input clock, T3 of steps 0-7
    output logic       en_comp,    // step 0 T1: compare memory position with address
    output logic       strobe1,    // step 8 T3
    output logic       strobe2,    // step 9 T1
    output logic       strobe4,    // step 9 T3
    output logic       late,       // complement of STROBE 3: step 8 T2 to step 0 T0
    output logic       int_face_clk // 153.75 kHz interface clock (Z18), one-clock enable
);
    logic [2:0] div8;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            step  <= 4'd0;
            phase <= 2'd0;
            div8  <= 3'd0;
        end else begin
            phase <= phase + 2'd1;
            if (phase == 2'd3) step <= (step == 4'd9) ? 4'd0 : step + 4'd1;
            if (phase == 2'd1) div8 <= div8 + 3'd1;
        end
    end

    assign div64        = step[3];
    assign phi_reg      = (phase == 2'd0) && (step != 4'd0) && (step != 4'd9);
    assign phi_out      = (phase == 2'd1) && !div64;
    assign phi_in       = (phase == 2'd3) && !div64;
    assign en_comp      = (step == 4'd0) && (phase == 2'd1);
    assign strobe1      = (step == 4'd8) && (phase == 2'd3);
    assign strobe2      = (step == 4'd9) && (phase == 2'd1);
    assign strobe4      = (step == 4'd9) && (phase == 2'd3);
    assign late         = ((step == 4'd8) && phase[1]) || (step == 4'd9) || ((step == 4'd0) && (phase == 2'd0));
    assign int_face_clk = (phase == 2'd1) && (div8 == 3'd7);

`ifdef FORMAL
    logic past = 1'b0;
    logic tail, decoded;       // STROBE 2 to STROBE 4, STROBE 1 to STROBE 4
    always_ff @(posedge clk) begin
        tail    <= rst_n && !strobe4 && (tail || strobe2);
        decoded <= rst_n && !strobe4 && (decoded || strobe1);
    end
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) begin
        if (!past) assume (!rst_n);
        else if (rst_n) begin
            assert (step <= 4'd9);
            assert (tail == (step == 4'd9 && phase > 2'd1));
            assert (decoded == ((step == 4'd8 && phase > 2'd3) || (step == 4'd9)));
            // What the proof of the processor assumes about its strobes.
            assert (!(en_comp && tail) && !(phi_reg && decoded) && (!strobe4 || (div64 && late && decoded && tail)));
            assert ($onehot0({phi_reg, phi_out, phi_in, strobe1, strobe2, strobe4}));
            cover (strobe4 && int_face_clk == 1'b0);
        end
    end
`endif
endmodule
