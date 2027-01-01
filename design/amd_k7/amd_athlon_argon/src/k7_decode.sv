// The decode pipeline from the windows of the fetch to lines of three MacroOps (specification 7.2).
//
// Clock 1 ends with the window in SCAN's registers; the line is ready for IDEC in clock 6.
module k7_decode
    import k7_pkg::*;
#(
    parameter logic MICRO = 1'b1                // 0: the operands for the microcode leave instead of its lines
) (
    input  logic       clk, rst_n,
    input  logic       flush,               // forget everything; windows of the new address follow
    input  mode_t      mode,                // constant from one flush to the next
    input  logic       in_v,
    input  win_t       in,
    output logic       in_ready,
    output logic       out_v,
    output mop_t [2:0] out,
    output info_t      info,
    input  logic       out_ready,
    // Microcode: exceptions, answers of the core
    input  logic       xc_v,
    input  exc_t       xc,
    input  logic [31:0] xc_eip,
    input  logic       slow, again, ret_end, seq_v, seq_yes,
    input  logic [31:0] seq_d,
    input  logic [3:0] xc_code,             // of a page fault
    input  logic       rf,                  // the next instruction has RF = 1
    output logic       exact, halted, stopped, shutdown
);
    logic       go;                         // the line may leave EDEC
    logic       move;                       // the stages before it move
    logic [1:0] piece_v, room;
    quad_t [1:0] piece;
    insn_t [2:0] insn, a2;
    logic [8:0]  entry, a2_entry, ed_entry;
    dec_t [2:0]  dec, ed;
    mop_t [2:0]  mop;
    logic        dead;                      // a redo was sent: wait for the flush

    k7_scan u_scan (.clk, .rst_n, .flush, .in_v, .in, .in_ready, .out_v(piece_v), .out(piece), .room);
    k7_align1 u_align1 (.clk, .rst_n, .flush, .one(mode.step), .in_v(piece_v), .in(piece), .room, .out(insn), .ready(move));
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
        about.lock  = ed[0].lock;
        about.modrm = ed[0].m;
        about.imm2  = ed[0].d32 ? ed[0].imm[47:32] : ed[0].imm[31:16];
    end

    assign go = !out_v || out_ready;

    // Vector path: the sequencer makes the lines, and the instruction stays in EDEC until the last one
    logic       u_active, u_last, u_v, u_after, vec, empty_;
    mop_t [2:0] u_line;
    info_t      u_info;
    assign vec  = MICRO && about.vec && !dead;
    assign move = go && (!u_active || (u_last && vec));
    k7_useq u_seq (.clk, .rst_n, .flush, .mode, .load(move && !flush), .entry(a2_entry), .ed_v(vec), .op(mop[0]), .about, .d32(ed[0].d32),
                   .xc_v, .xc, .xc_eip, .slow, .again, .ret_end, .seq_v, .seq_yes, .seq_d, .go, .active(u_active), .last(u_last), .out_v(u_v), .line(u_line),
                   .info(u_info), .after(u_after), .xc_code, .exact, .rf, .shutdown, .stopped, .halted);
    always_ff @(posedge clk) begin
        if (!rst_n || flush) begin
            for (int i = 0; i < 3; i++) begin a2[i].v <= 1'b0; ed[i].v <= 1'b0; end
            out_v <= 1'b0;
            dead  <= 1'b0;
            empty_ <= 1'b0;
        end else if (go) begin
            if (move) begin
                a2       <= insn;
                a2_entry <= entry;
                ed       <= dec;
                ed_entry <= a2_entry;
            end
            out      <= u_active ? u_line : line;
            info     <= u_active ? u_info : about;
            out_v    <= u_active ? u_v : ed[0].v && !dead;
            // Behind a write of a special register
            if (u_active ? u_v : ed[0].v && !dead) begin info.ser <= empty_ || (u_active && u_info.ser); empty_ <= u_active && u_after; end
            if (!u_active && ed[0].v && about.redo) dead <= 1'b1;
        end
    end
endmodule
