// Branch unit: resolves branches and microbranches, reads special
// registers and performs the protection checks of the microcode.
module k5_bru
    import k5_pkg::*;
    import k5_sys_pkg::*;
(
    input  logic        clk, rst_n,
    input  rs_t         h,
    input  logic [15:0] kill,
    input  logic        busy,          // the FPU uses result bus 4
    output logic        pop,
    output res_t        o,
    // Registered: redirection of the front end
    output logic        bad,           // branch mispredicted
    output logic [3:0]  btag,
    output logic [31:0] beip,
    output fpst_t       bfst,
    output logic        ubr_ok, ubr_bad,
    output logic [11:0] ubr_addr,
    output bpu_t        bp,
    // Special registers
    output logic [7:0]  ra,
    output logic [31:0] rarg,
    output logic [1:0]  rsel,
    output logic [31:0] rneip,
    input  logic [31:0] rd,
    // Actions of the system unit
    output logic        av,
    output logic [4:0]  aop,
    output logic [31:0] aa, ab,
    input  logic        adone,
    input  logic        agp,           // #GP(0)
    input  logic [31:0] ad,
    // State
    input  logic [31:0] cr0, cr4, efl, dr7,
    input  logic [1:0]  cpl,
    input  seg_t [12:0] seg,
    input  logic [1:0]  dlvx           // {event delivery, software interrupt}
);
    logic [31:0] a, b, ea, tgt, lt, ln;
    logic go, taken, pm, isbr, miss, umiss;
    logic [31:0] next;
    bru_op_t op;
    assign op = bru_op_t'(h.r.op);
    assign pm = cr0[0] && !efl[17];

    // ------------------------------------------------------------------
    // Protection checks
    logic cf;
    logic [4:0] cv;
    logic [15:0] ce;
    logic [1:0] dpl, rpl;
    logic [4:0] ty;                    // S and type
    logic pr;
    always_comb begin
        logic bad_, np;
        cf = 0; cv = h.r.imm[12:8]; ce = 0; bad_ = 0; np = 0;
        ty = a[12:8]; dpl = a[14:13]; pr = a[15]; rpl = b[1:0];
        case (h.r.imm[4:0])
            K_PM: if (!pm) begin cf = 1; cv = 6; end
            K_CPL0: cf = cpl != 0;
            K_IOPL: cf = cpl > efl[13:12];
            K_V86I: cf = efl[17] && efl[13:12] != 3;
            K_NUL: cf = a[15:2] == 0;
            K_DATA: begin                               // readable, DPL covers CPL and RPL unless conforming code
                bad_ = !ty[4] || (ty[3] && !ty[1]) || (!(ty[3] && ty[2]) && (dpl < cpl || dpl < rpl));
                np = !pr; ce = b[15:0];
            end
            K_SS: begin
                bad_ = !ty[4] || ty[3] || !ty[1] || dpl != b[17:16] || rpl != b[17:16];
                np = !pr; ce = b[15:0];
            end
            K_CODEJ: begin
                bad_ = !ty[4] || !ty[3] || (ty[2] ? dpl > cpl : rpl > cpl || dpl != cpl);
                np = !pr; ce = b[15:0];
            end
            K_CODER: begin
                bad_ = !ty[4] || !ty[3] || rpl < cpl || (ty[2] ? dpl > rpl : dpl != rpl);
                np = !pr; ce = b[15:0];
            end
            K_CODEG: begin bad_ = !ty[4] || !ty[3] || dpl > cpl; np = !pr; ce = b[15:0]; end
            K_CODET: begin
                bad_ = !ty[4] || !ty[3] || (ty[2] ? dpl > rpl : dpl != rpl);
                np = !pr; ce = b[15:0];
            end
            K_GATE: begin bad_ = dpl < cpl || dpl < rpl; np = !pr; ce = b[15:0]; end
            K_IDT: begin
                bad_ = !(ty == 5'h05 || ty == 5'h06 || ty == 5'h07 || ty == 5'h0e || ty == 5'h0f);
                np = !pr; ce = {5'b0, b[7:0], 3'b010};
            end
            K_IDTS: begin bad_ = dpl < cpl; ce = {5'b0, b[7:0], 3'b010}; end
            K_IDTL: begin bad_ = {21'b0, a[7:0], 3'b111} > seg[S_IDT].limit; ce = {5'b0, a[7:0], 3'b010}; end
            K_TSS: begin bad_ = b[2] || !(ty == 5'h01 || ty == 5'h09); np = !pr; ce = b[15:0]; end
            K_TSSB: begin bad_ = b[2] || !(ty == 5'h03 || ty == 5'h0b); np = !pr; ce = b[15:0]; end
            K_TSSD: begin bad_ = dpl < cpl || dpl < rpl; np = !pr && ty == 5'h05; ce = b[15:0]; end
            K_LDT: begin bad_ = ty != 5'h02; np = !pr; ce = b[15:0]; end
            K_LIM: cf = a > b;
            K_NZ: begin cf = a != 0; ce = b[15:0]; end
            K_Z: begin cf = a == 0; ce = b[15:0]; end
            K_CR: cf = (a[31] && !a[0]) || (a[29] && !a[30]);
            K_CSLIM: cf = a > seg[S_CS].limit;
            K_SEG, K_SEGW: if (h.r.fop[5:4] == 2'b11 || (h.r.imm[4:0] == K_SEGW && h.r.fop[5:3] == 1)) begin cf = 1; cv = 6; end
            K_DR: if (cr4[3] && h.r.fop[5:4] == 2'b10) begin cf = 1; cv = 6; end      // DR4, DR5 with CR4.DE
                  else if (dr7[13]) begin cf = 1; cv = 1; end
            K_TSC: if (efl[17]) begin cf = 1; cv = 6; end                 // the K5 raises #UD in V86 mode
                   else cf = cr4[2] && cpl != 0;
            default: ;
        endcase
        if (bad_) cf = 1;
        else if (np) begin
            cf = 1;
            cv = h.r.imm[4:0] == K_SS ? 5'd12 : h.r.imm[4:0] == K_LDT && cv == 10 ? 5'd10 : 5'd11;
        end
        if (h.r.imm[4:0] >= K_DATA && h.r.imm[4:0] <= K_CODEG || h.r.imm[4:0] == K_GATE || h.r.imm[4:0] == K_CODET || h.r.imm[4:0] == K_LDT ||
            (h.r.imm[4:0] >= K_TSS && h.r.imm[4:0] <= K_LDT) || h.r.imm[4:0] == K_TSSB || h.r.imm[4:0] == K_TSSD || h.r.imm[4:0] == K_NUL ||
            h.r.imm[4:0] == K_NZ || h.r.imm[4:0] == K_Z) ce[1:0] = 0;
        // Faults while an external event is delivered carry the EXT bit.
        if (dlvx == 2'b10) ce[0] = 1;
    end

    // ------------------------------------------------------------------
    logic c;
    logic [31:0] csb, lim;
    assign csb = seg[S_CS].base; assign lim = seg[S_CS].limit;
    always_comb begin
        ea = h.a[31:0]; if (h.r.ahi) ea = {24'b0, h.a[15:8]};
        a = h.r.asz == 1 ? {16'b0, ea[15:0]} : h.r.asz == 0 ? {24'b0, ea[7:0]} : ea;
        b = h.b[31:0];
        go = h.v && !kill[h.tag] && h.ar && h.br && h.fr && !busy;
        c = cond(h.r.cc, h.f);
        taken = 0; isbr = 0; tgt = h.r.imm;
        case (op)
            B_JCC: begin isbr = 1; taken = c; end
            B_JMP: begin isbr = 1; taken = 1; end
            B_JMPR: begin isbr = 1; taken = 1; tgt = h.r.sz == 1 ? {16'b0, ea[15:0]} : ea; end
            B_JCXZ: begin isbr = 1; taken = a == 0; end
            B_LOOP: begin isbr = 1; taken = a != 0; end
            B_LOOPCC: begin isbr = 1; taken = a != 0 && c; end
            default: ;
        endcase
        lt = csb + tgt; ln = csb + h.r.neip;
        next = taken ? tgt : h.r.neip;
        miss = isbr && (h.r.pt ? (!taken || h.r.ptgt != lt) : taken);
        umiss = op == B_UCC && c != h.r.pt;
        o = '0; o.tag = h.tag; o.v = go;
        ra = h.r.imm[7:0]; rarg = h.a[31:0]; rsel = h.r.cc[1:0]; rneip = h.r.neip;
        av = go && op == B_ACT; aop = h.r.imm[4:0]; aa = h.a[31:0]; ab = h.b[31:0];
        case (op)
            B_JCC, B_JMP, B_JMPR, B_JCXZ, B_LOOP, B_LOOPCC: begin
                o.d = {9'b0, next};
                if (taken && tgt > lim) begin o.fault = 1; o.vec = 13; end
            end
            B_SETCC: o.d = {9'b0, h.r.dhi ? {16'b0, 7'b0, c, 8'b0} : {31'b0, c}};
            B_FXCH: if (h.r.ea || h.r.eb) begin o.fault = 1; o.vec = 31; end
            B_RDSR: o.d = {9'b0, h.r.sz == 1 ? {16'b0, rd[15:0]} : rd};
            B_WRSR: o.d = {9'b0, h.r.cc[0] ? {8'b0, h.r.imm[31:8]} : a};
            B_CHK: begin o.fault = cf; o.vec = cv; o.err = ce; o.d = cv == 1 ? 41'h2000 : 41'h0; end
            B_FAULT: begin o.fault = 1; o.vec = h.r.imm[12:8]; o.err = {a[15:1], a[0] || dlvx == 2'b10}; end
            B_ACT: begin o.v = go && adone; o.d = {9'b0, ad}; o.fault = agp; o.vec = 13; end
            default: ;
        endcase
        if (op == B_CHK && !cf) o.vec = 0;
        pop = o.v;
    end
    always_ff @(posedge clk) begin
        bad <= o.v && miss && !o.fault; btag <= h.tag; beip <= next; bfst <= h.r.fst;
        ubr_ok <= o.v && op == B_UCC && !umiss;
        ubr_bad <= o.v && umiss;
        ubr_addr <= h.r.uaddr;
        bp <= '{o.v && isbr && !o.fault, taken, ln - 32'd1, lt};
        if (!rst_n) begin bad <= 0; ubr_ok <= 0; ubr_bad <= 0; bp.v <= 0; end
    end
endmodule
