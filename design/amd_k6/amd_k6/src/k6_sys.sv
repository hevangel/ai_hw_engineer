// Special registers of the K6: segments, control registers, EFLAGS without the
// six arithmetic flags, what is known about the last fault, and through an index
// everything that is seldom used. Unit X writes them, one per clock and never
// before the operation is sure to be committed.
module k6_sys
    import k6_pkg::*;
(
    input  logic             clk, rst_n,
    // From unit X
    input  logic [4:0]       num,
    output logic [31:0]      rdata,
    input  logic             we,
    input  logic [5:0]       typ,
    input  logic [31:0]      wdata,
    input  logic             retired,           // an x86 instruction is complete
    // A fault: the handler finds its kind in SR_FID
    input  logic             exc_v,
    input  logic [31:0]      exc_pc, exc_info,
    input  logic [5:0]       exc_code,
    input  logic [31:0]      fetch_a,           // of a page fault of the code
    input  logic [2:0]       fetch_code,
    // State
    output seg_t [15:0]      seg,
    output logic             pg, wp, cd, nw, pse, ci, user, ac,
    output logic             pm, vm,            // protected mode without V86 mode; V86 mode
    output logic [31:0]      cr3,
    output logic [7:0]       whcr,
    output logic             df,
    // One clock after the write
    output logic             tlb_flush,
    output logic             f_req, f_wb,       // empty the caches, until f_done
    input  logic             f_done
);
    logic [8:0][15:0] sel;
    seg_t [7:0]       d;                        // ES to GS, HS, TSS
    seg_t             ldt;
    logic        rf_new;                        // the instruction that loaded RF is not complete
    logic [31:0] cr0, cr2, cr4, efl, fpc, faddr, gdtb, idtb, idx;
    logic [16:0] fid;
    logic [8:0][7:0] acc;                       // access bytes of the segments; 8: LDT
    logic [15:0] gdtl, idtl;
    logic [1:0]  cpl;
    logic [63:0] tsc;
    logic [31:0] tsc_hi;
    logic [7:0]  tr12;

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

    // ---- Indexed: 0 to 7 debug registers; 2xh base, 3xh limit, 4xh attributes, 5xh access byte of a segment; 10h WHCR, 11h TR12 ----
    logic [7:0][31:0] dr;
    logic [31:0]      data;
    seg_t             is;
    always_comb begin
        is = idx[3:0] == 4'd8 ? ldt : d[idx[2:0]];
        case (idx[6:4])
            3'd0: data = dr[idx[2:0]];
            3'd1: data = {24'd0, idx[0] ? tr12 : whcr};
            3'd2: data = is.base;
            3'd3: data = is.limit;
            3'd5: data = {24'd0, acc[idx[3:0]]};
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
            SR_DATA:  rdata = data;
            default:  rdata = 32'd0;
        endcase

    // Limit in bytes, from the two halves of a descriptor
    function automatic logic [31:0] scale(logic [19:0] l, logic g);
        return g ? {l, 12'hfff} : {12'd0, l};
    endfunction

    always_ff @(posedge clk) begin
        tsc       <= tsc + 64'd1;
        if (num == SR_TSCL) tsc_hi <= tsc[63:32];
        tlb_flush <= 1'b0;
        if (f_done) f_req <= 1'b0;
        // RF holds during the instruction after the one that loads it (IRETD, a task switch)
        if (retired) begin
            rf_new <= 1'b0;
            if (!rf_new) efl[16] <= 1'b0;
        end
        if (we && typ[5:1] == R_WRSR[5:1]) unique case (num) inside
            [5'd0:5'd8]: sel[num[3:0]] <= wdata[15:0];
            SR_GDTB: gdtb <= wdata;
            SR_GDTL: gdtl <= wdata[15:0];
            SR_IDTB: idtb <= wdata;
            SR_IDTL: idtl <= wdata[15:0];
            SR_CR0: begin
                cr0       <= {wdata[31:29], 10'd0, wdata[18], 1'b0, wdata[16], 10'd0, wdata[5], 1'b1, wdata[3:0]};
                tlb_flush <= wdata[31] != cr0[31] || wdata[0] != cr0[0];
            end
            SR_EFL: begin
                efl    <= wdata & EFL_BITS;
                rf_new <= wdata[16];
            end
            SR_CR2: cr2 <= wdata;
            SR_CR3: begin
                cr3       <= wdata;
                tlb_flush <= 1'b1;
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
            SR_TSCL:  tsc[31:0] <= wdata;
            SR_TSCH:  tsc[63:32] <= wdata;
            SR_CACHE: begin
                f_req <= 1'b1;
                f_wb  <= wdata[0];
            end
            SR_IDX: idx <= wdata;
            SR_DATA: case (idx[6:4])
                3'd0: dr[idx[2:0]] <= wdata;
                3'd1: if (idx[0]) tr12 <= wdata[7:0]; else whcr <= wdata[7:0];
                3'd2: if (idx[3]) ldt.base <= wdata; else d[idx[2:0]].base <= wdata;
                3'd3: if (idx[3]) ldt.limit <= wdata; else d[idx[2:0]].limit <= wdata;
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
            s.v     = wdata[15];
            acc[num[3:0]] <= wdata[15:8];
            s.big   = wdata[22];
            // Code may be read with type bit 1, and never written; system segments are for the processor alone
            s.r     = !wdata[12] || !wdata[11] || wdata[9];
            s.w     = !wdata[12] || (!wdata[11] && wdata[9]);
            s.down  = wdata[12] && !wdata[11] && wdata[10];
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
        if (!rst_n) begin
            // DS table 26
            sel    <= '0;
            sel[1] <= 16'hf000;
            d      <= {8{32'd0, 32'hffff, 5'b11100}};
            d[1].base <= 32'hffff_0000;
            acc    <= {8'h82, 8'h8b, {7{8'h93}}};
            ldt    <= {32'd0, 32'hffff, 5'b11100};
            cr0    <= 32'h6000_0010;
            {cr2, cr3, cr4, efl} <= '0;
            rf_new <= 1'b0;
            {gdtb, idtb} <= '0;
            {gdtl, idtl} <= '1;
            cpl    <= 2'd0;
            tsc    <= '0;
            whcr   <= '0;
            tr12   <= '0;
            dr     <= '0;
            dr[7]  <= 32'h0000_0400;
            dr[6]  <= 32'hffff_0ff0;
            f_req  <= 1'b0;
        end
    end
endmodule
