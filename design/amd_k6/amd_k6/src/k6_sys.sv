// Special registers of the K6: segments, control registers, EFLAGS without the
// six arithmetic flags, what is known about the last fault, and through an index
// everything that is seldom used. Unit X writes them, one per clock and never
// before the operation is sure to be committed.
module k6_sys
    import k6_pkg::*;
#(
    parameter int GEN = 0,          // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
    parameter logic [3:0] STEP = GEN == 2 ? 4'hc : 4'h0
) (
    input  logic             clk, rst_n,
    // The time stamp counter goes on while the clock of the core stands
    input  logic             tsc_clk, tsc_rst_n,
    input  logic             model7,            // of the K6: EFER, STAR and their instructions
    input  logic [2:0]       bf,                // as sampled at RESET
    input  logic [6:0]       bist_bad,          // of the self-test after RESET
    // From unit X
    input  logic [4:0]       num,
    output logic [31:0]      rdata,
    input  logic             we,
    input  logic [5:0]       typ,
    input  logic [31:0]      wdata,
    input  logic [31:0]      ipc,               // of the instruction that writes
    input  logic             a32, d32,          // its sizes
    input  logic             retired,           // an x86 instruction is complete
    // Events and debugging
    input  logic             init,              // INIT was taken
    input  logic             smm,
    input  logic [31:0]      evt, trap,
    output logic             evt_we, efl_sti, efl_iret, efl_enter,
    output logic             intf, tf, rf, de,
    output logic [3:0][31:0] dr,                // DR0 to DR3, DR7
    output logic [31:0]      dr7,
    // A fault: the handler finds its kind in SR_FID
    input  logic             exc_v,
    input  logic [31:0]      exc_pc, exc_info,
    input  logic [5:0]       exc_code,
    input  logic [31:0]      fetch_a,           // of a page fault of the code
    input  logic [2:0]       fetch_code,
    // State
    output seg_t [15:0]      seg,
    output logic [8:0][15:0] sel,
    output logic             pg, wp, cd, nw, pse, ci, user, ac,
    output logic             pm, vm,            // protected mode without V86 mode; V86 mode
    output logic [31:0]      cr3,
    output logic [10:0]      whcr,              // write allocate limit in units of 4 Mbytes; 15 to 16 Mbytes
    output logic             df,
    output logic             ne, em, ts, mp,
    // Floating-point unit: status and control word, and what index 9xh selects
    input  logic [15:0]      fsw, fcw,
    input  logic [31:0]      f_rdata,
    output logic [2:0]       f_num,
    output logic             f_we,
    // One clock after the write
    output logic             tlb_flush, tlb_keep, // not the global pages
    output logic             f_req, f_wb,       // empty the caches, until f_done
    input  logic             f_done,
    // K6-2
    output logic             f_page,            // only of the page f_pa
    output logic [19:0]      f_pa,
    output logic [63:0]      uwccr,
    output logic [1:0]       ewbec,             // GEWBED, SEWBED
    output logic             dpe                // data prefetching
);
    seg_t [7:0]       d;                        // ES to GS, HS, TSS
    seg_t             ldt;
    logic        rf_new;                        // the instruction that loaded RF is not complete
    logic [31:0] cr0, cr2, cr4, efl, fpc, faddr, gdtb, idtb, idx;
    logic [16:0] fid;
    logic [8:0][7:0] acc;                       // access bytes of the segments; 8: LDT
    logic [15:0] gdtl, idtl;
    logic [1:0]  cpl;
    logic [63:0] tsc;
    logic [3:0]  efer;                          // EWBEC, DPE, SCE
    logic [31:0] pfir;
    logic [8:0]  wh;                            // the bits of WHCR in the K6
    logic        ext;                           // Model 7 or later
    logic [63:0] star;
    logic        inited;                        // INIT has run: EAX is 0 then, not the result of the self-test
    logic [31:0] tsc_hi;
    logic [7:0]  tr12;
    logic [63:0] mcar;
    logic [4:0]  mctr;
    logic [31:0] smbase, dr6, io_ip;
    logic [31:0] io;                            // trap dword, and 8: 32-bit addresses, 7:4 size
    logic        pages;                         // unit of the limit that the state map brings back

    // What depends on the model: ID table 19
    localparam bit MF = GEN == 2;
    localparam logic [31:0] FEATURES = GEN == 0 ? 32'h0080_05bf : MF ? 32'h8080_29bf : 32'h8080_09bf;
    localparam logic [31:0] CR4_BITS = MF ? 32'h0000_00df : 32'h0000_005f;
    // ASSUMPTION A215 of the K6-2: which stepping has which name
    localparam logic [383:0] NAME = GEN == 0 ? {"AMD-K6tm w/ multimedia extensions", 120'd0} :
        MF ? {"AMD-K6(tm)-2 Processor", 208'd0} : {"AMD-K6(tm) 3D processor", 200'd0};
    logic [31:0] signature;
    assign signature = GEN == 0 ? (model7 ? 32'h570 : 32'h562) : {24'h5, 4'h8, STEP};
    assign ext  = GEN != 0 || model7;
    // Model 8/[F:8] counts in 4 Mbytes in other bits (DS2 figures 36 and 47)
    logic [31:0] whcr_r;
    logic [10:0] whcr_f;
    assign whcr   = MF ? whcr_f : {3'd0, wh[7:0]};
    assign whcr_r = MF ? {whcr_f[10:1], 5'd0, whcr_f[0], 16'd0} : {23'd0, wh};
    assign ewbec  = MF ? efer[3:2] : 2'b00;
    assign dpe    = GEN == 1 || (MF && efer[1]);

    localparam logic [31:0] EFL_BITS = 32'h003f_7700;   // VM RF, ID VIP VIF AC, NT IOPL, DF IF TF

    // ---- Segments as the load and store units see them ----
    localparam seg_t ALL = '{base: 32'd0, limit: 32'hffff_ffff, v: 1'b1, r: 1'b1, w: 1'b1, down: 1'b0, big: 1'b1};
    always_comb begin
        seg       = {16{ALL}};                          // LS and MS
        seg[7:0]  = d;
        // 8 and 9: TS, the descriptor tables. Bit 31 of an address in 8 selects 9
        seg[8]    = '{base: gdtb, limit: {16'd0, gdtl}, v: 1'b1, r: 1'b1, w: 1'b1, down: 1'b0, big: 1'b1};
        seg[9]    = ldt;
    end
    assign {pg, cd, nw} = cr0[31:29];
    assign wp   = cr0[16];
    assign pse  = cr4[4];
    assign ci   = tr12[3];
    assign user = cpl == 2'd3;
    assign ac   = user && cr0[18] && efl[18];
    assign pm   = cr0[0] && !efl[17];
    assign vm   = cr0[0] && efl[17];
    assign df   = efl[10];
    assign {rf, intf, tf} = {efl[16], efl[9:8]};
    assign de   = cr4[3];
    assign ne   = cr0[5];
    assign {ts, em, mp} = cr0[3:1];
    logic wr;
    assign wr        = we && typ[5:1] == R_WRSR[5:1];
    assign f_num     = idx[2:0];
    assign f_we      = wr && num == SR_DATA && idx[7:4] == 4'd9;
    assign evt_we    = wr && num == SR_EVT;
    assign efl_sti   = wr && num == SR_EFLS && wdata[9] && !intf;
    assign efl_iret  = wr && num == SR_EFLI;
    assign efl_enter = wr && num == SR_EFLE;

    // ---- Indexed ----
    // 0 to 7: debug registers. 2xh base, 3xh limit, 4xh attributes, 5xh access byte of a segment, 6xh and 7xh attributes and
    // limit as in the state map of SMM; 80h, 81h: descriptor of the LDT
    // 90h to 96h FPU: control word, status, tags, instruction pointer, opcode and its selector, data pointer, its selector
    // A0h to ABh name for CPUID, B0h, B1h UWCCR, B2h PSOR, B3h PFIR, B4h a page leaves the caches, B5h reserved bits of CR4
    // 1Eh signature, 1Fh feature bits. 10h WHCR, 11h TR12, 12h, 13h MCAR, 14h MCTR, 15h base of SMM, 16h, 17h I/O trap dword and EIP, 18h bits for DR6
    logic [31:0]      data;
    seg_t             is;
    logic             big20, ldt_g;
    logic [19:0]      lim20, ldt_l;
    assign ldt_g = ldt.limit[31:20] != 12'd0;
    assign ldt_l = ldt_g ? ldt.limit[31:12] : ldt.limit[19:0];
    always_comb begin
        is = idx[3:0] == 4'd8 ? ldt : d[idx[2:0]];
        big20 = is.limit[31:20] != 12'd0;
        lim20 = big20 ? is.limit[31:12] : is.limit[19:0];
        case (idx[7:4])
            4'd0: data = !idx[2] ? dr[idx[1:0]] : idx[0] ? dr7 : dr6;
            4'd1: case (idx[3:0])
                4'd0: data = whcr_r;
                4'd1: data = {24'd0, tr12};
                4'd2: data = mcar[31:0];
                4'd3: data = mcar[63:32];
                4'd4: data = {27'd0, mctr};
                4'd5: data = smbase;
                4'd6: data = io;
                4'd7: data = io_ip;
                4'd9: data = {29'd0, MF, 1'b0, ext};
                4'd10: data = {28'd0, MF ? efer[3:1] : 3'd0, efer[0]};
                4'd11: data = star[31:0];
                4'd12: data = star[63:32];
                4'd13: data = inited ? 32'd0 : {25'd0, bist_bad};
                4'd14: data = signature;
                4'd15: data = FEATURES;
                default: data = trap;
            endcase
            4'd2: data = is.base;
            4'd3: data = is.limit;
            4'd5: data = {24'd0, acc[idx[3:0]]};
            4'd6: data = {20'd0, big20, is.big, 2'b00, acc[idx[3:0]]};
            4'd7: data = {12'd0, lim20};
            4'd8: data = idx[0] ? {ldt.base[31:24], ldt_g, ldt.big, 2'b00, ldt_l[19:16], acc[8], ldt.base[23:16]} : {ldt.base[15:0], ldt_l[15:0]};
            4'd9: data = f_rdata;
            4'd10: begin                                // the name, first byte lowest
                data = 32'd0;
                for (int i = 0; i < 4; i++) data[8 * i +: 8] = NAME[383 - 8 * (4 * int'(idx[3:0]) + i) -: 8];
            end
            4'd11: case (idx[2:0])
                3'd0: data = uwccr[31:0];
                3'd1: data = uwccr[63:32];
                3'd2: data = {23'd0, 1'b1, STEP, 1'b0, bf};     // DS2 3.2: NOL2, STEP, BF
                3'd3: data = pfir;
                3'd5: data = ~CR4_BITS;
                default: data = 32'd0;
            endcase
            default: data = {27'd0, is.v, is.r, is.w, is.down, is.big};
        endcase
    end

    always_comb
        unique case (num) inside
            [5'd0:5'd8]: rdata = {16'd0, sel[num[3:0]]};
            SR_GDTB:  rdata = gdtb;
            SR_GDTL:  rdata = {16'd0, gdtl};
            SR_IDTB:  rdata = idtb;
            SR_IDTL:  rdata = {16'd0, idtl};
            SR_CR0:   rdata = cr0;
            SR_EFL:   rdata = efl;
            SR_EVT:   rdata = evt;
            SR_FPC:   rdata = fpc;
            SR_CR2:   rdata = cr2;
            SR_CR3:   rdata = cr3;
            SR_CR4:   rdata = cr4;
            SR_CPL:   rdata = {30'd0, cpl};
            SR_FID:   rdata = {15'd0, fid};
            SR_FADDR: rdata = faddr;
            SR_TSCL:  rdata = tsc[31:0];
            SR_TSCH:  rdata = tsc_hi;                   // as it was when the low half was read
            SR_IDX:   rdata = idx;
            SR_SYNC:  rdata = {16'd0, fsw};             // reads of these two: is_fpsr
            SR_CACHE: rdata = {16'd0, fcw};
            SR_DATA:  rdata = data;
            default:  rdata = 32'd0;
        endcase

    // Limit in bytes, from the two halves of a descriptor
    function automatic logic [31:0] scale(logic [19:0] l, logic g);
        return g ? {l, 12'hfff} : {12'd0, l};
    endfunction

    // Present, readable, writable, expand down
    // Code may be read with type bit 1, and never written; system segments are for the processor alone
    function automatic logic [3:0] rights(logic [7:0] a);
        return {a[7], !a[4] || !a[3] || a[1], !a[4] || (!a[3] && a[1]), a[4] && !a[3] && a[2]};
    endfunction

    // ASSUMPTION: the counter starts at RESET, so it counts during the self-test too
    always_ff @(posedge tsc_clk) begin
        tsc <= tsc + 64'd1;
        if (wr && num == SR_TSCL) tsc[31:0] <= wdata;
        if (wr && num == SR_TSCH) tsc[63:32] <= wdata;
        if (!tsc_rst_n) tsc <= '0;
    end
    always_ff @(posedge clk) begin
        if (num == SR_TSCL) tsc_hi <= tsc[63:32];
        tlb_flush <= 1'b0;
        tlb_keep  <= 1'b0;
        if (f_done) f_req <= 1'b0;
        // RF holds during the instruction after the one that loads it (IRETD, a task switch)
        if (retired) begin
            rf_new <= 1'b0;
            if (!rf_new) efl[16] <= 1'b0;
        end
        if (wr) unique case (num) inside
            [5'd0:5'd8]: sel[num[3:0]] <= wdata[15:0];
            SR_GDTB: gdtb <= wdata;
            SR_GDTL: gdtl <= wdata[15:0];
            SR_IDTB: idtb <= wdata;
            SR_IDTL: idtl <= wdata[15:0];
            SR_CR0: begin
                cr0       <= {wdata[31:29], 10'd0, wdata[18], 1'b0, wdata[16], 10'd0, wdata[5], 1'b1, wdata[3:0]};
                tlb_flush <= wdata[31] != cr0[31] || wdata[0] != cr0[0];
            end
            SR_EFL, SR_EFLS, SR_EFLI, SR_EFLE: begin
                efl    <= wdata & EFL_BITS;
                rf_new <= wdata[16];
            end
            SR_CR2: cr2 <= wdata;
            SR_CR3: begin
                cr3       <= wdata;
                tlb_flush <= 1'b1;
                tlb_keep  <= MF && cr4[7];
            end
            SR_CR4: begin
                cr4       <= wdata;
                tlb_flush <= 1'b1;
            end
            SR_CPL: begin
                cpl <= wdata[1:0];
                // Bit 8, return to an outer level: data segments that it may not use are gone
                if (wdata[8])
                    for (int i = 0; i < 6; i++)
                        if (i != int'(CS) && i != int'(SS) && acc[i][4:2] != 3'b111 && acc[i][6:5] < wdata[1:0]) begin
                            sel[i] <= 16'd0;
                            d[i].v <= 1'b0;
                            acc[i] <= 8'd0;
                        end
            end
            SR_CACHE: begin
                f_req  <= 1'b1;
                f_wb   <= wdata[0];
                f_page <= 1'b0;
            end
            SR_IDX: idx <= wdata;
            SR_EVT: begin
                if (wdata[EV_IO]) begin
                    io    <= {wdata[31:16], 7'd0, a32, 1'b0, !wdata[4] && d32, !wdata[4] && !d32, wdata[4], wdata[3:0]};
                    io_ip <= ipc;
                end else if (wdata[EV_ENV]) begin       // DS table 33
                    for (int i = 0; i < 6; i++) begin
                        sel[i] <= i == int'(CS) ? smbase[19:4] : 16'd0;
                        d[i]   <= '{i == int'(CS) ? smbase : 32'd0, 32'hffff_ffff, 1'b1, 1'b1, 1'b1, 1'b0, 1'b0};
                        acc[i] <= 8'h93;
                    end
                    {cr0[31], cr0[3:2], cr0[0]} <= '0;
                    cr4       <= '0;
                    dr7       <= 32'h0000_0400;
                    efl       <= '0;
                    cpl       <= 2'd0;
                    tlb_flush <= 1'b1;
                end
            end
            SR_DATA: case (idx[7:4])
                4'd0: if (!idx[2]) dr[idx[1:0]] <= wdata;
                    else if (idx[0]) dr7 <= wdata & 32'hffff_23ff | 32'h0000_0400;
                    else dr6 <= wdata & 32'h0000_e00f | 32'hffff_0ff0;
                4'd1: case (idx[3:0])
                    4'd0: begin
                        wh     <= wdata[8:0];
                        whcr_f <= {wdata[31:22], wdata[16]};
                    end
                    4'd1: tr12 <= wdata[7:0] & 8'h08;
                    4'd2: mcar[31:0] <= wdata;
                    4'd3: mcar[63:32] <= wdata;
                    4'd4: mctr <= wdata[4:0];
                    4'd5: smbase <= wdata;
                    4'd10: efer <= wdata[3:0];
                    4'd11: star[31:0] <= wdata;
                    4'd12: star[63:32] <= wdata;
                    default: ;
                endcase
                // Attributes from the state map, then the limit
                4'd6: begin
                    acc[idx[3:0]] <= wdata[7:0];
                    pages <= wdata[11];
                    {d[idx[2:0]].v, d[idx[2:0]].r, d[idx[2:0]].w, d[idx[2:0]].down, d[idx[2:0]].big} <= {rights(wdata[7:0]), wdata[10]};
                end
                4'd7: d[idx[2:0]].limit <= scale(wdata[19:0], pages);
                4'd2: if (idx[3]) ldt.base <= wdata; else d[idx[2:0]].base <= wdata;
                4'd3: if (idx[3]) ldt.limit <= wdata; else d[idx[2:0]].limit <= wdata;
                4'd9: ;
                4'd10: ;
                4'd11: if (MF) case (idx[2:0])
                    3'd0: uwccr[31:0] <= wdata;
                    3'd1: uwccr[63:32] <= wdata;
                    3'd3: pfir <= wdata;
                    3'd4: begin
                        {f_req, f_page} <= 2'b11;
                        f_wb <= !wdata[0];
                        f_pa <= wdata[31:12];
                    end
                    default: ;
                endcase
                default: if (idx[3]) {ldt.v, ldt.r, ldt.w, ldt.down, ldt.big} <= wdata[4:0];
                    else {d[idx[2:0]].v, d[idx[2:0]].r, d[idx[2:0]].w, d[idx[2:0]].down, d[idx[2:0]].big} <= wdata[4:0];
            endcase
            default: ;
        endcase
        // Real mode: base and selector. ASSUMPTION: CS becomes writable, the limits stay. V86 mode: always 64 Kbytes
        if (we && typ == R_WRDR) begin
            sel[num[3:0]]         <= wdata[15:0];
            d[num[2:0]].base      <= {12'd0, wdata[15:0], 4'd0};
            {d[num[2:0]].v, d[num[2:0]].r, d[num[2:0]].w, d[num[2:0]].down} <= 4'b1110;
            acc[num[3:0]]         <= {1'b1, cpl, 5'b10011};
            if (efl[17]) begin
                d[num[2:0]].limit <= 32'h0000_ffff;
                d[num[2:0]].big   <= 1'b0;
            end
        end
        // Low half of a descriptor, then the high half with the type
        if (we && typ == R_WRDL) begin
            if (num[3]) begin
                ldt.base[15:0]  <= wdata[31:16];
                ldt.limit[15:0] <= wdata[15:0];
            end else begin
                d[num[2:0]].base[15:0]  <= wdata[31:16];
                d[num[2:0]].limit[15:0] <= wdata[15:0];
            end
        end
        if (we && typ == R_WRDH) begin
            seg_t s;
            s       = num[3] ? ldt : d[num[2:0]];
            s.base[31:16] = {wdata[31:24], wdata[7:0]};
            s.limit = scale({wdata[19:16], s.limit[15:0]}, wdata[23]);
            {s.v, s.r, s.w, s.down} = rights(wdata[15:8]);
            acc[num[3:0]] <= wdata[15:8];
            s.big   = wdata[22];
            if (num[3]) ldt <= s;
            else d[num[2:0]] <= s;
        end
        if (exc_v) begin
            fpc <= exc_pc;
            // Vector, error code pushed (bit 5), the selector in T15 is the code (6), page fault with its code (7, 10:8)
            case (exc_code[5:3])
                F_PAGE: begin
                    fid   <= {6'd0, exc_code[2:0], 8'h80 | 8'h2e};
                    faddr <= exc_info;
                end
                F_STK:   fid <= 17'h2c;
                F_ALIGN: fid <= 17'h31;
                F_TAB:   fid <= 17'h6d;
                F_TSS:   fid <= 17'h6a;
                F_OP: begin
                    fid <= exc_info[16:0];
                    if (exc_info[7]) begin                      // the decoder: a page fault of the code
                        fid[10:8] <= fetch_code;
                        faddr     <= fetch_a;
                    end
                end
                default: fid <= 17'h2d;
            endcase
        end
        if (!rst_n || init) begin
            // DS table 26
            sel    <= '0;
            sel[1] <= 16'hf000;
            d      <= {8{32'd0, 32'hffff, 5'b11100}};
            d[1].base <= 32'hffff_0000;
            acc    <= {8'h82, 8'h8b, {7{8'h93}}};
            ldt    <= {32'd0, 32'hffff, 5'b11100};
            cr0    <= {1'b0, rst_n ? cr0[30:29] : 2'b11, 29'h0000_0010};    // INIT keeps CD and NW
            {cr2, cr3, cr4, efl} <= '0;
            rf_new <= 1'b0;
            {gdtb, idtb} <= '0;
            {gdtl, idtl} <= '1;
            cpl    <= 2'd0;
            dr     <= '0;
            dr7    <= 32'h0000_0400;
            dr6    <= 32'hffff_0ff0;
            tlb_flush <= 1'b1;
        end
        if (init) inited <= 1'b1;
        if (!rst_n) begin
            inited <= 1'b0;
            efer   <= MF ? 4'b0010 : 4'b0000;
            {uwccr, pfir} <= '0;
            f_page <= 1'b0;
                               // INIT keeps EFER and STAR (DS table 65)
            star   <= '0;
            {wh, whcr_f, tr12} <= '0;
            {mcar, mctr} <= '0;
            smbase <= 32'h0003_0000;
            f_req  <= 1'b0;
        end
    end
endmodule
