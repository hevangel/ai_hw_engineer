// amd_am29501a.sv — AMD Am29501(A) multi-port pipelined processor
//
// Contract: the Am29501A datasheet, AMD publication 03564 Rev B
// (Issue Date May 1987; see ../references/README.md for SHA256s and
// the transcription). An 8-bit Byte-Slice register-ALU: six 8-bit
// pipeline registers (A1-A3, B1-B3) with per-register source muxes,
// an 8-bit ALU with full internal carry lookahead and four
// arithmetic/logic operations under four carry modes, two
// bidirectional byte ports (DIO, MIO) and one input byte port (MI),
// all controlled by 29 direct microcode bits (I0-I28) with no
// instruction encoding.
//
// Timing: all outputs are combinational from the register outputs and
// pad inputs; every register captures its selected source on the CP
// LOW-to-HIGH transition, with all mux sources (including the ALU
// result) read from pre-edge state.
//
// Ports use the series pad-split convention: dio_i/mio_i are the pad
// inputs (readable as DI/LSP regardless of the output enable); dio_o/
// dio_oe_o and mio_o/mio_oe_o are the driven values and output
// enables for the three-state pads.
//
// There is no reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29501a (
    input  wire       cp,
    // 29 direct microcode bits
    input  wire [28:0] i_i,
    // ALU and sign-extend inputs
    input  wire       cin_i,
    input  wire       sein_i,
    // byte ports: MI input, DIO and MIO bidirectional (pad split)
    input  wire [7:0] mi_i,
    input  wire [7:0] dio_i,
    output logic [7:0] dio_o,
    output logic       dio_oe_o,
    input  wire [7:0] mio_i,
    output logic [7:0] mio_o,
    output logic       mio_oe_o,
    // status pins
    output logic       cout_o,
    output logic       p_o,      // active LOW
    output logic       g_o,      // active LOW
    output logic       ovr_o,
    output logic       zero_o,   // open-collector pad, value here
    output logic       seout_o
`ifdef FORMAL
    // formal observation of the register state
    ,
    output wire [7:0] form_a1_o,
    output wire [7:0] form_a2_o,
    output wire [7:0] form_a3_o,
    output wire [7:0] form_b1_o,
    output wire [7:0] form_b2_o,
    output wire [7:0] form_b3_o
`endif
);

    // ------------------------------------------------------------------
    // Register file (power-up zero; no reset pin — spec ledger)
    // ------------------------------------------------------------------
    logic [7:0] a1_q, a2_q, a3_q, b1_q, b2_q, b3_q;

    // ------------------------------------------------------------------
    // ALU operand muxes (Tables 10/11)
    // ------------------------------------------------------------------
    logic [7:0] alu_r, alu_s;
    logic [7:0] alu_y;
    logic       alu_cout, alu_pbar, alu_gbar, alu_ovr;
    logic       alu_zero, alu_seout;

    always_comb begin
        case (i_i[25:23])
            3'd0:    alu_r = a1_q;
            3'd1:    alu_r = a2_q;
            3'd2:    alu_r = a3_q;
            3'd3:    alu_r = b1_q;
            3'd4:    alu_r = b2_q;
            3'd5:    alu_r = b3_q;
            3'd6:    alu_r = {8{sein_i}};  // sign-extend input
            default: alu_r = 8'h00;        // arithmetic zero
        endcase
        case (i_i[28:26])
            3'd0:    alu_s = a1_q;
            3'd1:    alu_s = a2_q;
            3'd2:    alu_s = a3_q;
            3'd3:    alu_s = b1_q;
            3'd4:    alu_s = b2_q;
            3'd5:    alu_s = b3_q;
            3'd6:    alu_s = mi_i;         // MSP (MI port input)
            default: alu_s = mio_i;        // LSP (MIO port input)
        endcase
    end

    // ------------------------------------------------------------------
    // The 8-bit ALU. Arithmetic goes through one effective adder:
    // op 00: R + S + CIN        (a=R,   b=S,   c=CIN)
    // op 01: R - S - CIN        (a=R,   b=~S,  c=~CIN)  true borrow
    // op 10: R + CIN            (a=R,   b=0,   c=CIN)
    // op 11: -R + S - CIN       (a=S,   b=~R,  c=~CIN)  true borrow
    // Logic (carry mode 11): XOR/AND/NOT/OR on R and S.
    // ------------------------------------------------------------------
    logic [7:0] a_eff, b_eff;
    logic       c_eff;
    logic [8:0] sum_full;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [8:0] g_sum;
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0] lo7;
    /* verilator lint_on UNUSEDSIGNAL */
    logic       cout_int, c7, p_int, g_int;
    logic [7:0] y_logic;

    always_comb begin
        case (i_i[22:21])
            2'b01: begin
                a_eff = alu_r;
                b_eff = ~alu_s;
                c_eff = ~cin_i;
            end
            2'b10: begin
                a_eff = alu_r;
                b_eff = 8'h00;
                c_eff = cin_i;
            end
            2'b11: begin
                a_eff = alu_s;
                b_eff = ~alu_r;
                c_eff = ~cin_i;
            end
            default: begin  // 00: R + S + CIN
                a_eff = alu_r;
                b_eff = alu_s;
                c_eff = cin_i;
            end
        endcase
        sum_full = {1'b0, a_eff} + {1'b0, b_eff} + {8'b0, c_eff};
        lo7 = a_eff[6:0] + b_eff[6:0] + {7'b0, c_eff};
        cout_int = sum_full[8];
        c7 = lo7[7];            // carry into the MSB (lo7[6:0] are the
                                // low sum bits, not needed)
        p_int = &(a_eff ^ b_eff);
        // byte generate = carry out of a + b (separate c-free sum)
        g_sum = {1'b0, a_eff} + {1'b0, b_eff};
        g_int = g_sum[8];
        case (i_i[22:21])
            2'b00: y_logic = alu_r ^ alu_s;   // R XOR S
            2'b01: y_logic = alu_r & alu_s;   // R AND S
            2'b10: y_logic = ~alu_r;          // not R
            default: y_logic = alu_r | alu_s; // R OR S
        endcase
    end

    always_comb begin
        if (i_i[20:19] == 2'b11) begin
            // logic operations: carries inactive (Table 9 starred
            // values COUT=L, P=H, G=H)
            alu_y = y_logic;
            alu_cout = 1'b0;
            alu_pbar = 1'b1;
            alu_gbar = 1'b1;
            alu_ovr = 1'b0;
        end else begin
            alu_y = sum_full[7:0];
            alu_ovr = c7 ^ cout_int;
            case (i_i[20:19])
                2'b00: begin  // normal operating mode
                    alu_cout = cout_int;
                    alu_pbar = ~p_int;
                    alu_gbar = ~g_int;
                end
                2'b01: begin  // inhibit carry mode
                    alu_cout = 1'b0;
                    alu_pbar = 1'b1;
                    alu_gbar = 1'b1;
                end
                default: begin  // force carry mode
                    alu_cout = 1'b1;
                    alu_pbar = ~p_int;
                    alu_gbar = 1'b0;
                end
            endcase
        end
        alu_zero = ~|alu_y;
        alu_seout = alu_s[7];
    end

    // ------------------------------------------------------------------
    // Output port muxes (Tables 1/2) with the disable bits
    // ------------------------------------------------------------------
    always_comb begin
        dio_oe_o = ~i_i[0];
        case (i_i[3:2])
            2'b00:   dio_o = a2_q;
            2'b01:   dio_o = a3_q;
            2'b10:   dio_o = b2_q;
            default: dio_o = b3_q;
        endcase
        mio_oe_o = ~i_i[1];
        case (i_i[6:4])
            3'd0:    mio_o = a1_q;
            3'd1:    mio_o = a2_q;
            3'd2:    mio_o = a3_q;
            3'd3:    mio_o = b1_q;
            3'd4:    mio_o = b2_q;
            3'd5:    mio_o = b3_q;
            3'd6:    mio_o = alu_y;
            default: mio_o = dio_i;  // DI passthrough
        endcase
        cout_o = alu_cout;
        p_o = alu_pbar;
        g_o = alu_gbar;
        ovr_o = alu_ovr;
        zero_o = alu_zero;
        seout_o = alu_seout;
    end

    // ------------------------------------------------------------------
    // Register commits (Tables 3-8) on the CP LOW-to-HIGH transition;
    // all mux sources read pre-edge state (NBA sampling)
    // ------------------------------------------------------------------
    always_ff @(posedge cp) begin
        case (i_i[8:7])
            2'b00:   a1_q <= mi_i;   // MSP (MI)
            2'b01:   a1_q <= dio_i;  // DI (DIO)
            2'b10:   a1_q <= b3_q;   // preceding register
            default: a1_q <= a1_q;   // hold
        endcase
        case (i_i[10:9])
            2'b00:   a2_q <= mio_i;  // LSP (MIO)
            2'b01:   a2_q <= alu_y;
            2'b10:   a2_q <= a1_q;
            default: a2_q <= a2_q;
        endcase
        case (i_i[12:11])
            2'b00:   a3_q <= mi_i;
            2'b01:   a3_q <= alu_y;
            2'b10:   a3_q <= a2_q;
            default: a3_q <= a3_q;
        endcase
        case (i_i[14:13])
            2'b00:   b1_q <= mi_i;
            2'b01:   b1_q <= dio_i;
            2'b10:   b1_q <= a3_q;
            default: b1_q <= b1_q;
        endcase
        case (i_i[16:15])
            2'b00:   b2_q <= mio_i;
            2'b01:   b2_q <= alu_y;
            2'b10:   b2_q <= b1_q;
            default: b2_q <= b2_q;
        endcase
        case (i_i[18:17])
            2'b00:   b3_q <= mi_i;
            2'b01:   b3_q <= alu_y;
            2'b10:   b3_q <= b2_q;
            default: b3_q <= b3_q;
        endcase
    end

`ifdef FORMAL
`include "amd_am29501a_props.sv"
`endif

endmodule

`default_nettype wire
