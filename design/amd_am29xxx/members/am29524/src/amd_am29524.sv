// amd_am29524.sv — AMD Am29524 (dual 7-deep) / Am29525 (dual 8-deep) pipeline registers
//
// Functional contract: AMD Am29524/Am29525 PRELIMINARY datasheet (1986 Array
// Processing and Digital Signal Processing Handbook, p. 134, Order # 07593A;
// block diagrams BD006030 [Am29524] and BD006020 [Am29525]).
//
// ASSUMPTION: Order # 07593A does not print binary truth tables for I1..I0
// and S3..S0. Instruction decode follows the Am29520 family convention
// (00 = single 14/16-deep cascade push, 01 = B-stack shift/load,
// 10 = A-stack shift/load, 11 = hold), and S3..S0 selects the 16:1 MUX
// in exact left-to-right BD006030 / BD006020 diagram order. See spec/spec.md.

`default_nettype none

module amd_am29524 #(
    parameter bit VARIANT_9525 = 1'b0   // 0 = Am29524 (7-deep + Zero + D), 1 = Am29525 (8-deep)
) (
    input  wire        clk_i,
    input  wire [7:0]  d_i,
    input  wire        i1_i,
    input  wire        i0_i,
    input  wire        s3_i,
    input  wire        s2_i,
    input  wire        s1_i,
    input  wire        s0_i,
    input  wire        oe_i,       // active-LOW OE pin (HIGH -> Y undriven)
    output logic [7:0] y_o,
    output logic       y_oe_o
`ifdef FORMAL
    ,
    output wire [7:0]  form_a0_o, form_a1_o, form_a2_o, form_a3_o,
    output wire [7:0]  form_a4_o, form_a5_o, form_a6_o, form_a7_o,
    output wire [7:0]  form_b0_o, form_b1_o, form_b2_o, form_b3_o,
    output wire [7:0]  form_b4_o, form_b5_o, form_b6_o, form_b7_o
`endif
);

    // ------------------------------------------------------------------
    // Two 8-bit shift stacks (no reset pin; power-up zeroed in sim)
    // ------------------------------------------------------------------
    logic [7:0] a0_q, a1_q, a2_q, a3_q, a4_q, a5_q, a6_q;
    logic [7:0] b0_q, b1_q, b2_q, b3_q, b4_q, b5_q, b6_q;
    logic [7:0] a7_q, b7_q;

    // ASSUMPTION: Am29520 family instruction encoding for I1,I0
    logic push_all, shift_b, shift_a;
    always_comb begin
        push_all = (~i1_i) & (~i0_i);   // I1 I0 = 00: A <- D, B <- A_last
        shift_b  = (~i1_i) & i0_i;      // I1 I0 = 01: B <- D, A holds
        shift_a  = i1_i    & (~i0_i);   // I1 I0 = 10: A <- D, B holds
        // I1 I0 = 11: hold all registers
    end

    always_ff @(posedge clk_i) begin
        if (push_all) begin
            a0_q <= d_i;
            a1_q <= a0_q;
            a2_q <= a1_q;
            a3_q <= a2_q;
            a4_q <= a3_q;
            a5_q <= a4_q;
            a6_q <= a5_q;
            b1_q <= b0_q;
            b2_q <= b1_q;
            b3_q <= b2_q;
            b4_q <= b3_q;
            b5_q <= b4_q;
            b6_q <= b5_q;
            b0_q <= VARIANT_9525 ? a7_q : a6_q;
        end else if (shift_b) begin
            b0_q <= d_i;
            b1_q <= b0_q;
            b2_q <= b1_q;
            b3_q <= b2_q;
            b4_q <= b3_q;
            b5_q <= b4_q;
            b6_q <= b5_q;
        end else if (shift_a) begin
            a0_q <= d_i;
            a1_q <= a0_q;
            a2_q <= a1_q;
            a3_q <= a2_q;
            a4_q <= a3_q;
            a5_q <= a4_q;
            a6_q <= a5_q;
        end
    end

    generate
        if (VARIANT_9525) begin : gen_stage7
            always_ff @(posedge clk_i) begin
                if (push_all) begin
                    a7_q <= a6_q;
                    b7_q <= b6_q;
                end else if (shift_b) begin
                    b7_q <= b6_q;
                end else if (shift_a) begin
                    a7_q <= a6_q;
                end
            end
        end else begin : gen_unused7
            always_comb begin
                a7_q = 8'h00;
                b7_q = 8'h00;
            end
        end
    endgenerate

    // ------------------------------------------------------------------
    // 16:1 output MUX in left-to-right BD006030 / BD006020 diagram order
    // ------------------------------------------------------------------
    always_comb begin
        y_oe_o = ~oe_i;
        case ({s3_i, s2_i, s1_i, s0_i})
            4'h0: y_o = a0_q;
            4'h1: y_o = a1_q;
            4'h2: y_o = a2_q;
            4'h3: y_o = a3_q;
            4'h4: y_o = a4_q;
            4'h5: y_o = a5_q;
            4'h6: y_o = a6_q;
            4'h7: y_o = VARIANT_9525 ? a7_q : 8'h00;
            4'h8: y_o = b0_q;
            4'h9: y_o = b1_q;
            4'hA: y_o = b2_q;
            4'hB: y_o = b3_q;
            4'hC: y_o = b4_q;
            4'hD: y_o = b5_q;
            4'hE: y_o = b6_q;
            4'hF: y_o = VARIANT_9525 ? b7_q : d_i;
        endcase
    end

`ifdef FORMAL
    assign form_a0_o = a0_q; assign form_a1_o = a1_q;
    assign form_a2_o = a2_q; assign form_a3_o = a3_q;
    assign form_a4_o = a4_q; assign form_a5_o = a5_q;
    assign form_a6_o = a6_q; assign form_a7_o = a7_q;
    assign form_b0_o = b0_q; assign form_b1_o = b1_q;
    assign form_b2_o = b2_q; assign form_b3_o = b3_q;
    assign form_b4_o = b4_q; assign form_b5_o = b5_q;
    assign form_b6_o = b6_q; assign form_b7_o = b7_q;
`include "amd_am29524_props.sv"
`endif

endmodule

`default_nettype wire
