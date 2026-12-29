// The decode pipeline from the windows of the fetch to lines of three MacroOps (specification 7.2).
//
// Clock 1 ends with the window in SCAN's registers; the line is ready for IDEC in clock 6.
module k7_decode
    import k7_pkg::*;
(
    input  logic       clk, rst_n,
    input  logic       flush,               // forget everything; windows of the new address follow
    input  mode_t      mode,                // constant from one flush to the next
    input  logic       in_v,
    input  win_t       in,
    output logic       in_ready,
    output logic       out_v,
    output mop_t [2:0] out,
    output info_t      info,
    input  logic       out_ready
);
    logic       go;                         // the stages after ALIGN1 move
    logic [1:0] piece_v, room;
    quad_t [1:0] piece;
    insn_t [2:0] insn, a2;
    logic [8:0]  entry, a2_entry, ed_entry;
    dec_t [2:0]  dec, ed;
    mop_t [2:0]  mop;
    logic        dead;                      // a redo was sent: wait for the flush

    k7_scan u_scan (.clk, .rst_n, .flush, .in_v, .in, .in_ready, .out_v(piece_v), .out(piece), .room);
    k7_align1 u_align1 (.clk, .rst_n, .flush, .in_v(piece_v), .in(piece), .room, .out(insn), .ready(go));
    k7_mectl u_mectl (.in(insn[0]), .entry);

    for (genvar i = 0; i < 3; i++) begin : place
        k7_align2 u_align2 (.in(a2[i]), .d32(mode.d32), .out(dec[i]));
        k7_edec u_edec (.in(ed[i]), .mode, .mop(mop[i]));
    end

    // EDEC: up to the first instruction with wrong predecode bits
    mop_t [2:0] line;
    info_t      about;
    always_comb begin
        about = '0;
        line  = '0;
        for (int i = 0; i < 3; i++) begin
            about.eip[i]   = ed[i].eip;
            about.len[i]   = ed[i].len;
            about.cl[i]    = ed[i].cl;
            about.taken[i] = ed[i].v && ed[i].taken;
            if (ed[i].v && ed[i].bad && !about.redo) begin
                about.redo     = 1'b1;
                about.redo_eip = ed[i].eip;
                about.redo_cl  = ed[i].cl;
            end
            if (!about.redo) line[i] = mop[i];
            else about.taken[i] = 1'b0;
            if (about.taken[i]) about.target = ed[i].target;
        end
        about.vec   = ed[0].v && !ed[0].bad && ed[0].vec && line[0].exc == X_NONE;
        about.entry = ed_entry;
        about.rep   = ed[0].rep;
        about.opc   = ed[0].op;
        about.modrm = ed[0].m;
        about.imm2  = ed[0].d32 ? ed[0].imm[47:32] : ed[0].imm[31:16];
    end

    assign go = !out_v || out_ready;
    always_ff @(posedge clk) begin
        if (!rst_n || flush) begin
            for (int i = 0; i < 3; i++) begin a2[i].v <= 1'b0; ed[i].v <= 1'b0; end
            out_v <= 1'b0;
            dead  <= 1'b0;
        end else if (go) begin
            a2       <= insn;
            a2_entry <= entry;
            ed       <= dec;
            ed_entry <= a2_entry;
            out      <= line;
            info     <= about;
            out_v    <= ed[0].v && !dead;
            if (ed[0].v && about.redo) dead <= 1'b1;
        end
    end
endmodule
