// System unit: actions that need the bus or the whole machine idle (cache
// invalidation, special and interrupt acknowledge cycles, halt, shutdown and
// clock control states), the model-specific registers and the self-test.
module k5_act
    import k5_pkg::*;
    import k5_sys_pkg::*;
(
    input  logic        clk, rst_n,
    // Microcode actions (B_ACT)
    input  logic        av,
    input  logic [4:0]  aop,
    input  logic [31:0] aa, ab,
    output logic        adone, agp,
    output logic [31:0] ad,
    input  logic        cancel,        // the waiting action was flushed
    // Requests of the retirement unit, made with an empty pipeline
    input  creqop_t     cop,
    output logic        cdone,
    input  logic [31:0] csrc, ctgt,    // branch trace: EIP of the branch and of its target
    input  logic [15:0] ccs, ctcs,
    input  logic [2:0]  cmode,         // {V86, protected, 32-bit code}
    input  logic        wake,          // an interrupt ends the halt state
    output logic        halted, shut, stopped, prdy,
    input  logic        stpclk, rs,    // STPCLK# and R/S# asserted
    output logic        smion, smioff,
    // Memory system
    input  logic        sbempty, midle, ewbe_ok,
    output xreq_t       xq,
    input  logic        xdone,
    input  logic [7:0]  xdata,
    output logic        ilpg,
    output logic [31:0] ilpg_la,
    output areq_t       tq,
    input  logic        tdone,
    input  logic [31:0] tdata,
    // Model-specific registers
    input  logic [31:0] msrhiw,
    output logic [31:0] msrlo, msrhi,
    output logic [63:0] tsc,
    output logic [7:0]  hwcr,
    input  logic [31:0] wa_pa,
    output logic        wa_ok,
    input  logic        mchk, mchk_pen,
    input  logic [31:0] mc_addr,
    input  logic [4:0]  mc_type,
    output logic        mcreq,
    input  logic        mctaken,
    // Self-test
    input  logic        bist,
    output logic [8:0]  bistres,
    output logic        bistbusy
);
    typedef enum logic [3:0] {A_IDLE, A_DRAIN, A_X1, A_X2, A_X3, A_SHUT, A_STOP, A_REHALT, A_PRDY, A_ARRAY, A_BIST} st_t;
    st_t st;
    logic fromc;                        // working for the retirement unit
    logic [4:0] op;
    logic [31:0] mcar, watmcr, wapmrr, aptr;
    logic [4:0] mctr;
    logic drained, msrok, arr;
    assign drained = sbempty && midle && ewbe_ok;
    always_comb case (aa)
        32'h0, 32'h1, 32'h10, 32'h82, 32'h83, 32'h85, 32'h86: msrok = 1;
        default: msrok = 0;
    endcase
    assign arr = aa == 32'h82;

    // Write allocation: three protected ranges (AMD 21326F)
    assign wa_ok = hwcr[4] && !(watmcr[16] && wa_pa[31:18] == 14'h2 && wa_pa[17:16] >= 2'd2) && !(watmcr[16] && wa_pa[31:18] == 14'h3) &&
                   !(watmcr[17] && wa_pa[31:16] >= wapmrr[15:0] && wa_pa[31:16] <= wapmrr[31:16]) &&
                   !(watmcr[18] && wa_pa[31:16] >= watmcr[15:0]);

    assign bistres = 9'd0; assign bistbusy = st == A_BIST;

    always_comb begin
        xq = '0; xq.v = (st == A_X1 || st == A_X2 || st == A_X3 || st == A_REHALT); xq.op = X_BUS;
        case (op)
            AC_INVD: begin if (st == A_X1) xq.op = X_INVD; xq.be = 8'h02; end
            AC_WBINVD: begin if (st == A_X1) xq.op = X_WBINVD; xq.be = st == A_X3 ? 8'h02 : 8'h08; end
            AC_FACK: begin if (st == A_X1) xq.op = X_WBINVD; xq.be = 8'h10; end
            AC_INTA: xq.op = X_INTA;
            AC_HALT: xq.be = 8'h04;
            AC_STOP: begin xq.be = 8'h04; xq.addr = 32'h10; end
            AC_SHUT: xq.be = 8'h01;
            default: begin                               // branch trace, SDG table 4-4
                xq.be = 8'h20;
                if (st == A_X1) begin xq.addr = {12'b0, ccs, 4'b0}; xq.data = csrc; end
                else begin xq.addr = {1'b1, cmode[2:1], cmode[0], 8'b0, ctcs, 4'b0}; if (cmode[2]) xq.addr[30:29] = 2'b11; xq.data = ctgt; end
            end
        endcase
        if (st == A_REHALT) begin xq.be = 8'h04; xq.addr = 0; end
        tq = '{st == A_ARRAY, op == AC_WRMSR, aptr, ab};
    end
    assign ilpg_la = aa;
    always_comb begin
        ilpg = st == A_IDLE && av && aop == AC_INVLPG && !adone;
        smion = ilpgx(AC_SMION); smioff = ilpgx(AC_SMIOFF);
    end
    function automatic logic ilpgx(input logic [4:0] k);
        return st == A_DRAIN && op == k && drained && !cancel;
    endfunction

    logic second;                       // the operation has a second cycle
    assign second = op == AC_INVD || op == AC_WBINVD || op == AC_FACK || op == AC_BTM;
    always_ff @(posedge clk) begin
        adone <= 0; cdone <= 0; agp <= 0;
        tsc <= tsc + 64'd1;
        if (mchk) begin
            mcar <= mc_addr; mctr <= mc_type;
            if (mchk_pen) mcreq <= 1;
        end
        if (mctaken) mcreq <= 0;
        if (wake) begin halted <= 0; shut <= 0; end
        case (st)
            A_IDLE: if (cop != C_NONE && !cdone) begin
                fromc <= 1; st <= A_DRAIN;
                case (cop)
                    C_FLUSH: op <= AC_FACK;
                    C_STOP: op <= AC_STOP;
                    C_SHUT: op <= AC_SHUT;
                    C_PRDY: op <= AC_DRAIN;
                    default: op <= AC_BTM;
                endcase
                if (cop == C_PRDY) begin st <= A_PRDY; end
            end else if (av && !adone && !cancel) begin
                fromc <= 0; op <= aop;
                case (aop)
                    AC_INVLPG: adone <= 1;
                    AC_RDMSR: if (!msrok) begin adone <= 1; agp <= 1; end
                    else if (arr) begin st <= A_ARRAY; aptr <= ab; end
                    else begin
                        adone <= 1; msrhi <= 0;
                        case (aa[7:0])
                            8'h00: ad <= mcar;
                            8'h01: begin ad <= {27'b0, mctr}; mctr[0] <= 0; end
                            8'h10: begin ad <= tsc[31:0]; msrhi <= tsc[63:32]; end
                            8'h83: ad <= {24'b0, hwcr};
                            8'h85: ad <= watmcr;
                            default: ad <= wapmrr;
                        endcase
                    end
                    AC_WRMSR: if (!msrok) begin adone <= 1; agp <= 1; end
                    else st <= A_DRAIN;
                    default: st <= A_DRAIN;
                endcase
            end
            A_DRAIN: if (cancel && !fromc) st <= A_IDLE;
            else if (drained) case (op)
                AC_DRAIN, AC_SMION, AC_SMIOFF, AC_BIST, AC_PROBE: begin
                    st <= A_IDLE; adone <= 1; ad <= {23'b0, bistres};
                end
                AC_WRMSR: begin
                    st <= A_IDLE; adone <= 1;
                    case (aa[7:0])
                        8'h00: mcar <= ab;
                        8'h01: mctr <= ab[4:0];
                        8'h10: tsc <= {msrhiw, ab};
                        8'h83: hwcr <= ab[7:0];
                        8'h85: watmcr <= ab & 32'h7ffff;
                        8'h86: wapmrr <= ab;
                        default: begin st <= A_ARRAY; aptr <= msrhiw; adone <= 0; end
                    endcase
                end
                default: st <= A_X1;
            endcase
            A_X1: if (xdone) begin
                if (second) st <= A_X2;
                else begin
                    st <= A_IDLE;
                    if (op == AC_STOP) begin st <= A_STOP; stopped <= 1; end
                    else if (op == AC_SHUT) begin st <= A_SHUT; shut <= 1; cdone <= fromc; if (fromc) st <= A_IDLE; end
                    else begin
                        if (op == AC_HALT) halted <= 1;
                        adone <= 1; ad <= {24'b0, xdata};
                    end
                end
            end
            A_X2: if (xdone && op == AC_WBINVD) st <= A_X3;
            else if (xdone) begin
                st <= A_IDLE;
                if (fromc) cdone <= 1; else adone <= 1;
            end
            A_X3: if (xdone) begin
                st <= A_IDLE;
                if (fromc) cdone <= 1; else adone <= 1;
            end
            A_SHUT: if (cancel) st <= A_IDLE;
            A_STOP: if (!stpclk) begin
                stopped <= 0;
                if (halted) st <= A_REHALT; else begin st <= A_IDLE; cdone <= 1; end
            end
            A_REHALT: if (xdone) begin st <= A_IDLE; cdone <= 1; end
            A_PRDY: if (drained && rs) prdy <= 1;
            else if (!rs) begin prdy <= 0; st <= A_IDLE; cdone <= 1; end
            A_ARRAY: if (tdone) begin st <= A_IDLE; adone <= 1; ad <= tdata; msrhi <= aptr; end
            default: st <= A_IDLE;
        endcase
        if (!rst_n) begin
            st <= A_IDLE; halted <= 0; shut <= 0; stopped <= 0; prdy <= 0; tsc <= 0; hwcr <= 0; watmcr <= 0; wapmrr <= 0;
            mcar <= 0; mctr <= 0; mcreq <= 0; msrhi <= 0; ad <= 0; aptr <= 0; op <= 0; fromc <= 0;
        end
    end
    assign msrlo = ad;
endmodule
