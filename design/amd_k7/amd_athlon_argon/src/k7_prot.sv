// Checks of a descriptor or gate in one clock, for microcode (specification 8.10): type, level, presence.
//
// The kinds are G_ in k7_pkg.sv. The first check that fails names the exception; all of these take the selector as error code.
module k7_prot
    import k7_pkg::*;
(
    input  logic [31:0] hi,                     // high half of the descriptor
    input  logic [1:0]  rpl, level, cpl,        // of the selector; for STACK, IGATE: the one that counts; of the program
    input  logic [4:0]  kind,
    input  logic        tss,                    // the selector comes from a task state segment
    output exc_t        exc,
    output logic        ok,                     // for LAR, LSL, VERR, VERW
    output logic [1:0]  next                    // level of the code behind a transfer
);
    logic       s, p, code, conf, rw, outer;
    logic [3:0] t;
    logic [1:0] dpl, need;
    exc_t       bad;
    always_comb begin
        {p, dpl, s, t} = hi[15:8];
        code  = s && t[3];
        conf  = code && t[2];
        rw    = t[1];
        need  = cpl > rpl ? cpl : rpl;
        outer = dpl >= need;                    // the program may use it
        bad   = tss ? X_TS : X_GPS;
        next  = cpl;
        ok    = 1'b1;
        exc   = X_NPS;
        unique case (kind)
            G_DATA:   ok = s && (!code || rw) && (conf || outer);
            G_STACK:  begin ok = s && !code && rw && dpl == level && rpl == level; exc = X_SSS; end
            G_JCODE:  ok = code && (conf ? dpl <= cpl : dpl == cpl && rpl <= cpl);
            G_GCODE:  begin ok = code && dpl <= cpl; if (!conf) next = dpl; end
            G_JGCODE: ok = code && (conf ? dpl <= cpl : dpl == cpl);
            G_RCODE, G_TCODE: begin ok = code && (rpl >= cpl || kind == G_TCODE) && (conf ? dpl <= rpl : dpl == rpl); next = rpl; end
            G_VCODE:  begin ok = code && !conf && dpl == 2'd0; next = 2'd0; end
            G_GATE:   ok = outer;
            G_IGATE:  ok = !s && t inside {4'd5, 4'd6, 4'd7, 4'd14, 4'd15} && dpl >= level;
            G_TSS:    ok = !s && t inside {4'd1, 4'd9} && outer;
            G_TSSG:   ok = !s && t inside {4'd1, 4'd9};
            G_TSSB:   ok = !s && t inside {4'd3, 4'd11};
            G_LDT:    begin ok = !s && t == 4'd2; if (tss) exc = X_TS; end
            G_LAR:    ok = (s || t inside {[4'd1:4'd5], 4'd9, 4'd11, 4'd12}) && (conf || outer);
            G_LSL:    ok = (s || t inside {4'd1, 4'd2, 4'd3, 4'd9, 4'd11}) && (conf || outer);
            G_VERR:   ok = s && (!code || rw) && (conf || outer);
            G_VERW:   ok = s && !code && rw && outer;
            default:  ok = 1'b0;
        endcase
        if (!ok) exc = bad;
        else if (p) exc = X_NONE;
        if (kind[4]) exc = X_NONE;
    end
endmodule
