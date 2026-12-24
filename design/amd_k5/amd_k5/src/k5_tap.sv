// IEEE 1149.1 test access port of the K5 (SDG 20007E, "Boundary Scan
// Architecture Support"): controller, 5-bit instruction register and the
// boundary scan, identification, bypass and self-test result registers.
module k5_tap #(
    parameter int MODEL = 1,
    parameter int STEPPING = 4,
    parameter int N = 262                       // boundary scan cells
) (
    input  logic          tck, tms, tdi, trst_n,
    output logic          tdo, tdo_oe,
    input  logic [N-1:0]  cap,                  // values at the pins
    output logic [N-1:0]  upd,                  // values of the output and control cells
    output logic          extest,               // pins follow the update register
    output logic          highz, all1, all0,
    output logic          usehdt, runbist,
    input  logic [8:0]    bistres
);
    typedef enum logic [3:0] {
        TLR, RTI, SDS, CDR, SHDR, E1D, PDR, E2D, UDR, SIS, CIR, SHIR, E1I, PIR, E2I, UIR
    } tap_t;
    // Table 4-6
    localparam logic [4:0] EXTEST = 5'd0, SAMPLE = 5'd1, IDCODE = 5'd2, HIGHZ = 5'd3, ALL1 = 5'd4, ALL0 = 5'd5, USEHDT = 5'd6, RUNBIST = 5'd7;
    // ASSUMPTION A3: version number and bond option, given as X in table 4-5, are 0.
    localparam logic [31:0] ID = {4'h0, 1'b0, 3'b000, 4'h5, 4'(MODEL), 4'(STEPPING), 11'h001, 1'b1};
    tap_t st;
    logic [4:0] ir, irs;
    logic [N-1:0] bsr;
    logic [31:0] id;
    logic [8:0] br;
    logic byp;
    always_ff @(posedge tck or negedge trst_n)
        if (!trst_n) st <= TLR;
        else case (st)
            TLR: st <= tms ? TLR : RTI;
            RTI: st <= tms ? SDS : RTI;
            SDS: st <= tms ? SIS : CDR;
            CDR: st <= tms ? E1D : SHDR;
            SHDR: st <= tms ? E1D : SHDR;
            E1D: st <= tms ? UDR : PDR;
            PDR: st <= tms ? E2D : PDR;
            E2D: st <= tms ? UDR : SHDR;
            UDR: st <= tms ? SDS : RTI;
            SIS: st <= tms ? TLR : CIR;
            CIR: st <= tms ? E1I : SHIR;
            SHIR: st <= tms ? E1I : SHIR;
            E1I: st <= tms ? UIR : PIR;
            PIR: st <= tms ? E2I : PIR;
            E2I: st <= tms ? UIR : SHIR;
            default: st <= tms ? SDS : RTI;
        endcase
    always_ff @(posedge tck) case (st)
        CIR: irs <= IDCODE;                     // as the SDG says; IEEE 1149.1 asks for xxx01
        SHIR: irs <= {tdi, irs[4:1]};
        CDR: begin bsr <= cap; id <= ID; br <= bistres; byp <= 0; end
        SHDR: case (ir)
            EXTEST, SAMPLE: bsr <= {tdi, bsr[N-1:1]};
            IDCODE: id <= {tdi, id[31:1]};
            RUNBIST: br <= {tdi, br[8:1]};
            default: byp <= tdi;
        endcase
        default: ;
    endcase
    // Outputs and update registers change on the falling edge.
    always_ff @(negedge tck or negedge trst_n)
        if (!trst_n) begin ir <= IDCODE; tdo <= 0; tdo_oe <= 0; end
        else begin
            if (st == TLR) ir <= IDCODE;
            else if (st == UIR) ir <= irs;
            tdo_oe <= st == SHIR || st == SHDR;
            if (st == SHIR) tdo <= irs[0];
            else case (ir)
                EXTEST, SAMPLE: tdo <= bsr[0];
                IDCODE: tdo <= id[0];
                RUNBIST: tdo <= br[0];
                default: tdo <= byp;
            endcase
        end
    always_ff @(negedge tck) if (st == UDR && (ir == EXTEST || ir == SAMPLE)) upd <= bsr;
    assign extest = ir == EXTEST || ir == RUNBIST;     // RUNBIST drives the preloaded pattern
    assign highz = ir == HIGHZ;
    assign all1 = ir == ALL1;
    assign all0 = ir == ALL0;
    assign usehdt = ir == USEHDT;
    assign runbist = ir == RUNBIST;
endmodule
