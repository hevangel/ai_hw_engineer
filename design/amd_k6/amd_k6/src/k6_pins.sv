// Pins of the K6 that do not belong to bus cycles: reset and its options, the
// interrupts and other asynchronous inputs, Tri-State Test mode.
module k6_pins
#(
    parameter bit SIX = 1'b0                     // K6-2, Model 8/[F:8]: BF = 110 is 6.0
) (
    input  logic        clk, ce,                 // as in k6_biu
    input  logic        reset,
    input  logic [2:0]  bf,
    input  logic        brdyc_n, flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n, a20m_n,
    output logic        rst_n,
    output logic [2:0]  bf_q,                    // BF as sampled at RESET
    output logic [3:0]  ratio,                   // processor clocks in two clocks of CLK
    output logic        drive_hi,                //  drivers of A[20:3], ADS#, HITM#, W/R#
    output logic        float_all,               // Tri-State Test mode
    // Requests, until they are taken
    output logic        nmi_q, init_q, flush_q, smi_q,
    input  logic        nmi_ack, init_ack, flush_ack, smi_ack,
    output logic        intr_q, stpclk_q, ignne_q, a20m_q
);
    // ASSUMPTION: asynchronous inputs count after two samples
    logic [8:0] s1, s2, s3;
    logic       test;
    logic       rising_nmi, rising_init, rising_flush, rising_smi;
    assign {rising_nmi, rising_init, rising_flush, rising_smi} = s2[3:0] & ~s3[3:0];
    assign {a20m_q, ignne_q, stpclk_q, intr_q} = s2[7:4];
    assign rst_n = !s2[8];
    always_ff @(posedge clk) begin
        if (nmi_ack) nmi_q <= 1'b0;
        if (init_ack) init_q <= 1'b0;
        if (flush_ack) flush_q <= 1'b0;
        if (smi_ack) smi_q <= 1'b0;
        if (ce) begin
            s1 <= {reset, !a20m_n, !ignne_n, !stpclk_n, intr, nmi, init, !flush_n, !smi_n};
            s2 <= s1;
            s3 <= s2;
            if (rising_nmi) nmi_q <= 1'b1;
            if (rising_init) begin
                init_q <= 1'b1;
                nmi_q  <= 1'b0;                  // DS 7.4
            end
            if (rising_flush) flush_q <= 1'b1;
            if (rising_smi) smi_q <= 1'b1;
            // The last sample with RESET high counts
            if (reset) begin
                // DS table 13, in halves
                case (bf)
                    3'b000: ratio <= 4'd9;
                    3'b001: ratio <= 4'd10;
                    3'b010: ratio <= 4'd8;
                    3'b011: ratio <= 4'd11;
                    3'b100: ratio <= 4'd5;
                    3'b101: ratio <= 4'd6;
                    3'b110: ratio <= SIX ? 4'd12 : 4'd4;
                    3'b111: ratio <= 4'd7;
                endcase
                bf_q      <= bf;
                drive_hi  <= !brdyc_n;
                float_all <= 1'b0;
                test      <= !flush_n;
            end else if (s1[8]) float_all <= test;
        end
        if (!rst_n) {nmi_q, init_q, flush_q, smi_q} <= 4'd0;
    end
endmodule
