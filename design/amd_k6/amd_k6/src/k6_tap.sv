// The boundary-scan Test Access Port of the K6 (DS 11.3, IEEE 1149.1): the controller, the
// instruction register, the bypass and identification registers, and the shift and output
// stages of the boundary-scan register. Everything runs on TCK.
module k6_tap
#(
    parameter logic [31:0] IDCODE = 32'h2056_0003
) (
    input  logic         tck, tms, tdi,
    input  logic         arst_n,            // TRST#, and RESET as the processor sampled it
    output logic         tdo, tdo_oe,
    input  logic [280:0] capture,
    output logic [280:0] update,
    output logic         extest, highz
);
    typedef enum logic [3:0] {RESET, IDLE, SEL_DR, CAP_DR, SH_DR, EX1_DR, PAU_DR, EX2_DR, UPD_DR,
        SEL_IR, CAP_IR, SH_IR, EX1_IR, PAU_IR, EX2_IR, UPD_IR} state_t;
    state_t st;
    logic [4:0]   ir, irs;                  // the instruction, and the shift register in front of it
    logic [280:0] bsr;
    logic [31:0]  id;
    logic         bypass;

    localparam logic [4:0] I_EXTEST = 5'h00, I_SAMPLE = 5'h01, I_IDCODE = 5'h02, I_HIGHZ = 5'h03;
    logic on_bsr;                           // every other code is BYPASS
    assign on_bsr = ir == I_EXTEST || ir == I_SAMPLE;
    assign extest = ir == I_EXTEST;
    assign highz  = ir == I_HIGHZ;

    always_ff @(posedge tck or negedge arst_n) begin
        if (!arst_n) begin
            st <= RESET;
            ir <= I_IDCODE;
        end else begin
            case (st)
                RESET:          st <= tms ? RESET : IDLE;
                IDLE:           st <= tms ? SEL_DR : IDLE;
                SEL_DR:         st <= tms ? SEL_IR : CAP_DR;
                CAP_DR, SH_DR:  st <= tms ? EX1_DR : SH_DR;
                EX1_DR:         st <= tms ? UPD_DR : PAU_DR;
                PAU_DR:         st <= tms ? EX2_DR : PAU_DR;
                EX2_DR:         st <= tms ? UPD_DR : SH_DR;
                UPD_DR, UPD_IR: st <= tms ? SEL_DR : IDLE;
                SEL_IR:         st <= tms ? RESET : CAP_IR;
                CAP_IR, SH_IR:  st <= tms ? EX1_IR : SH_IR;
                EX1_IR:         st <= tms ? UPD_IR : PAU_IR;
                PAU_IR:         st <= tms ? EX2_IR : PAU_IR;
                default:        st <= tms ? UPD_IR : SH_IR;       // EX2_IR
            endcase
            if (st == RESET) ir <= I_IDCODE;
            if (st == UPD_IR) ir <= irs;
        end
    end

    // The shift registers load in the Capture states and move towards TDO in the Shift states
    always_ff @(posedge tck) begin
        if (st == CAP_IR) irs <= 5'b00001;
        if (st == SH_IR) irs <= {tdi, irs[4:1]};
        if (st == CAP_DR) begin
            if (on_bsr) bsr <= capture;
            id     <= IDCODE;
            bypass <= 1'b0;
        end
        if (st == SH_DR) begin
            if (on_bsr) bsr <= {tdi, bsr[280:1]};
            id     <= {tdi, id[31:1]};
            bypass <= tdi;
        end
    end
    // The output register; TDO changes at the falling edge
    always_ff @(negedge tck or negedge arst_n)
        if (!arst_n) {tdo_oe, update} <= '0;
        else begin
            tdo_oe <= st == SH_DR || st == SH_IR;
            if (st == UPD_DR && on_bsr) update <= bsr;
        end
    always_ff @(negedge tck)
        tdo <= st == SH_IR ? irs[0] : on_bsr ? bsr[0] : ir == I_IDCODE ? id[0] : bypass;
endmodule
