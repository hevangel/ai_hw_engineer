// Special registers: control, debug and segment registers, the system bits
// of EFLAGS, the x87 environment and the microcode's private registers.
// Writes happen at retirement, one per clock.
module k5_sreg
    import k5_pkg::*;
    import k5_sys_pkg::*;
#(parameter int MODEL = 1, parameter int STEPPING = 4) (
    input  logic        clk, rst_n,
    // B_WRSR at retirement
    input  logic        we,
    input  logic [7:0]  wa,
    input  logic [31:0] wd,
    // B_RDSR
    input  logic [7:0]  ra,
    input  logic [31:0] rarg,          // CPUID leaf
    input  logic [1:0]  rsel,          // CPUID register
    input  logic [31:0] rneip,
    output logic [31:0] rd,
    // Retirement
    input  logic        eipwn,         // eipw after this clock's retirement
    input  logic        eipv,          // new architectural EIP
    input  logic [31:0] eipn,
    input  logic        done,          // an instruction completed
    input  logic        evload,        // event accepted
    input  logic [7:0]  evvec,
    input  logic [15:0] everr,
    input  logic [3:0]  evist,
    input  logic        evrf,          // the saved EFLAGS image has RF set
    input  logic        cr2v,
    input  logic [31:0] cr2n,
    input  logic [3:0]  dr6set,        // breakpoints hit
    input  logic        dr6bs, dr6bd,
    input  logic        iov, ioin,     // an I/O instruction completed
    input  logic [15:0] iop,
    input  logic [31:0] ioesi, ioecx, ioedi,
    input  logic        fpv,           // x87 pointer update
    input  logic [10:0] fpop,
    input  logic [31:0] fpip,
    input  logic        fdv,
    input  logic [31:0] fda,
    input  logic [15:0] fdsn,
    input  logic        fxv,           // x87 status update
    input  logic [13:0] fx,
    input  logic        fstv,
    input  fpst_t       fstn,
    input  logic [7:0][1:0] ftagc,     // class of each physical register
    input  logic        haltset, haltclr, smi_halt,
    input  logic        smion, smioff,
    input  logic [31:0] msrlo, msrhi,
    input  logic [63:0] tsc,
    // State
    output logic [31:0] cr0, cr3, cr4,
    output logic [31:0] efl,           // system bits
    output logic [1:0]  cpl,
    output seg_t [12:0] seg,
    output logic [3:0][31:0] dr,
    output logic [31:0] dr7,
    output logic [31:0] aeip,
    output logic [15:0] fcw,
    output logic [5:0]  fexc,
    output logic        fes,           // unmasked x87 exception pending
    output fpst_t       afst,
    output logic        dlv,           // an event is being delivered
    output logic [7:0]  ovec,          // ... its vector
    output logic [3:0]  oist,
    output logic        eipw,          // B_WRSR EIP executed in this instruction
    output logic        nmim, smm,
    output logic [1:0]  inhib,         // interrupts held off: {this, next instruction}
    output logic [1:0]  inht,          // ... and debug exceptions, after loading SS
    output logic        tlbf, tlbg, linv,
    output logic [31:0] msrhiw         // SR_MSRHI written by WRMSR
);
    logic [31:0] cr2, smbase, tmp0, tmp1, tmp2, tmp3, sminfo, ioeip, ioesi_q, ioecx_q, ioedi_q, fip, fdp, eipo;
    logic [31:0] dr6;
    logic [15:0] fcs, fds, err;
    logic [10:0] fop;
    logic [2:0] fcc3;                  // C3, C2, C0
    logic fc1, fsf, rfn, irf, haltq;
    logic [7:0] vec;
    logic [3:0] ist;
    logic [3:0] n;
    assign n = wa[3:0];
    assign ovec = vec; assign oist = ist;
    assign efl[31:22] = 0; assign efl[7:0] = 8'h02; assign efl[11] = 0; assign efl[15] = 0;
    logic [21:0] es;
    assign efl[21:16] = es[21:16]; assign efl[14:12] = es[14:12]; assign efl[10:8] = es[10:8];
    localparam logic [21:0] EMASK = 22'h3f7700;
    assign fes = |(fexc & ~fcw[5:0]);

    // ------------------------------------------------------------------
    // CPUID (AMD 20734J table 11)
    localparam logic [31:0] SIG = 32'h00000500 + 32'(MODEL) * 32'h10 + 32'(STEPPING);
    localparam logic [31:0] FEAT = MODEL == 0 ? 32'h000003bf : 32'h000021bf;
    logic [127:0] id;
    always_comb begin
        id = '0;
        case (rarg)
            0: id = {32'h69746e65, 32'h444d4163, 32'h68747541, 32'h1};
            1: id = {FEAT, 32'h0, 32'h0, SIG};
            32'h80000000: if (MODEL != 0) id[31:0] = 32'h80000005;
            32'h80000001: if (MODEL != 0) id = {FEAT, 32'h0, 32'h0, SIG};
            32'h80000002: if (MODEL != 0) id = {32'h65636f72, 32'h5020296d, 32'h7428354b, 32'h2d444d41};
            32'h80000003: if (MODEL != 0) id = {96'h0, 32'h726f7373};
            // TLB: 128 entries 4-way; D cache 8 KB, I cache 16 KB, 4-way, 32-byte lines
            32'h80000005: if (MODEL != 0) id = {32'h10040120, 32'h08040120, 32'h04800000, 32'h0};
            default: ;
        endcase
    end

    logic [15:0] ftw;
    always_comb for (int i = 0; i < 8; i++) ftw[2*i +: 2] = afst.v[i] ? ftagc[afst.map[i]] : 2'b11;
    logic [15:0] fsw;
    assign fsw = {fes, fcc3[2], afst.top, fcc3[1], fc1, fcc3[0], fes, fsf, fexc};
    seg_t rs;
    always_comb begin
        rs = ra[3:0] < 13 ? seg[ra[3:0]] : '0;
        case (ra) inside
            SR_CR0: rd = cr0;
            SR_CR2: rd = cr2;
            SR_CR3: rd = cr3;
            SR_CR4: rd = cr4;
            [SR_DR0:SR_DR3]: rd = dr[ra[1:0]];
            SR_DR6, 8'h0c: rd = dr6;
            SR_DR7, 8'h0d: rd = dr7;
            [8'h10:8'h1c]: rd = {16'b0, rs.sel};
            [8'h20:8'h2c]: rd = rs.base;
            [8'h30:8'h3c]: rd = rs.limit;
            [8'h40:8'h4c]: rd = {20'b0, rs.attr};
            SR_EFL: rd = {efl[31:17], efl[16] | irf, efl[15:0]};
            SR_EIP: rd = aeip;
            SR_NEIP: rd = rneip;
            SR_CPL: rd = {30'b0, cpl};
            SR_VEC: rd = {24'b0, vec};
            SR_ERR: rd = {16'b0, err};
            SR_IST: rd = {28'b0, ist};
            SR_EIPO: rd = eipo;
            SR_SMBASE: rd = smbase;
            SR_TMP0: rd = tmp0;
            SR_TMP1: rd = tmp1;
            SR_TMP2: rd = tmp2;
            SR_TMP3: rd = tmp3;
            SR_NMIM: rd = {31'b0, nmim};
            SR_SMINFO: rd = sminfo;
            SR_IOEIP: rd = ioeip;
            SR_IOESI: rd = ioesi_q;
            SR_IOECX: rd = ioecx_q;
            SR_IOEDI: rd = ioedi_q;
            SR_HALTED: rd = {31'b0, haltq};
            SR_FCW: rd = {16'b0, fcw};
            SR_FSW: rd = {16'b0, fsw};
            SR_FTW: rd = {16'b0, ftw};
            SR_FIP: rd = fip;
            SR_FCS: rd = {16'b0, fcs};
            SR_FDP: rd = fdp;
            SR_FDS: rd = {16'b0, fds};
            SR_FOP: rd = {21'b0, fop};
            SR_MSRLO: rd = msrlo;
            SR_MSRHI: rd = msrhi;
            SR_TSCLO: rd = tsc[31:0];
            SR_TSCHI: rd = tsc[63:32];
            SR_CPUID: rd = id[{rsel, 5'b0} +: 32];
            default: rd = 0;
        endcase
    end

    // ------------------------------------------------------------------
    localparam logic [11:0] ADATA = 12'h093, ACODE = 12'h09b;
    logic [19:0] rawl;                 // limit field of a descriptor
    assign rawl = {wd[19:16], seg[n < 13 ? n : 4'd0].limit[15:0]};
    always_ff @(posedge clk) begin
        tlbf <= 0; tlbg <= 0; linv <= 0;
        eipw <= eipwn;
        if (eipv) aeip <= eipn;
        if (done) begin
            // RF lasts until the next instruction has completed.
            if (!rfn) es[16] <= 0;
            rfn <= 0;
            inhib <= {inhib[0], 1'b0}; inht <= {inht[0], 1'b0};
        end
        if (iov) begin
            sminfo <= {iop, 14'b0, 1'b1, ioin}; ioeip <= aeip; ioesi_q <= ioesi; ioecx_q <= ioecx; ioedi_q <= ioedi;
        end else if (done) sminfo[1] <= 0;
        if (cr2v) cr2 <= cr2n;
        dr6[3:0] <= dr6[3:0] | dr6set;
        if (dr6bs) dr6[14] <= 1;
        if (dr6bd) dr6[13] <= 1;
        if (evload && evvec == 1) dr7[13] <= 0;      // general detect ends with the trap
        if (fpv) begin fip <= fpip; fcs <= seg[S_CS].sel; fop <= fpop; end
        if (fdv) begin fdp <= fda; fds <= fdsn; end
        if (fxv) begin
            fexc <= fexc | fx[5:0];
            if (fx[6]) fsf <= 1;
            if (fx[11]) fcc3 <= {fx[10], fx[9], fx[7]}; else if (fx[9]) fcc3[1] <= fx[7];
            if (fx[12]) fc1 <= fx[8];
        end
        if (fstv) afst <= fstn;
        if (haltset) haltq <= 0;
        if (smi_halt) haltq <= 1; else if (haltclr) haltq <= 0;
        if (smion) smm <= 1;
        if (smioff) smm <= 0;
        if (evload) begin
            vec <= evvec; err <= everr; ist <= evist; dlv <= 1; irf <= evrf; eipo <= aeip; eipw <= 0; inhib <= 0; inht <= 0; rfn <= 0;
        end
        if (evload && evvec == 2) nmim <= 1;
        if (we) case (wa) inside
            SR_CR0: begin
                cr0 <= (wd & 32'he005003f) | 32'h10;
                if (cr0[31] != wd[31] || cr0[0] != wd[0]) begin tlbf <= 1; tlbg <= 1; linv <= 1; end
                if (cr0[16] != wd[16]) linv <= 1;
            end
            SR_CR2: cr2 <= wd;
            SR_CR3: begin cr3 <= wd & 32'hfffff018; tlbf <= 1; linv <= 1; end
            SR_CR4: begin cr4 <= wd & 32'hdf; tlbf <= 1; tlbg <= 1; linv <= 1; end
            [SR_DR0:SR_DR3]: dr[wa[1:0]] <= wd;
            SR_DR6, 8'h0c: dr6 <= (wd & 32'he00f) | 32'hffff0ff0;
            SR_DR7, 8'h0d: dr7 <= (wd & 32'hffff23ff) | 32'h400;
            [8'h10:8'h1c]: seg[n].sel <= wd[15:0];
            [8'h20:8'h2c]: seg[n].base <= wd;
            [8'h30:8'h3c]: seg[n].limit <= wd;
            [8'h40:8'h4c]: begin seg[n].attr <= wd[11:0]; seg[n].nul <= !wd[7]; end
            [8'h50:8'h5c]: begin seg[n].limit <= {16'b0, wd[15:0]}; seg[n].base[23:0] <= {seg[n].base[23:16], wd[31:16]}; end
            [8'h60:8'h6c]: begin
                seg[n].base[31:16] <= {wd[31:24], wd[7:0]};
                seg[n].limit <= wd[23] ? {rawl, 12'hfff} : {12'b0, rawl};
                seg[n].attr <= {wd[23:20], wd[15:8]}; seg[n].nul <= 0;
            end
            [8'h70:8'h7c]: begin
                seg[n].sel <= wd[15:0]; seg[n].base <= {12'b0, wd[15:0], 4'b0};
                seg[n].attr[7:0] <= efl[17] ? 8'hf3 : 8'h93; seg[n].nul <= 0;
            end
            [8'h80:8'h8c]: begin seg[n].sel <= wd[15:0]; seg[n].nul <= 1; seg[n].attr <= 0; end
            SR_EFL: begin es <= wd[21:0] & EMASK; rfn <= wd[16]; end
            SR_EFLC: es <= es & ~wd[21:0];
            SR_EFLS: es <= es | (wd[21:0] & EMASK);
            SR_EIP: aeip <= wd;
            SR_CPL: cpl <= wd[1:0];
            SR_SMBASE: smbase <= wd;
            SR_TMP0: tmp0 <= wd;
            SR_TMP1: tmp1 <= wd;
            SR_TMP2: tmp2 <= wd;
            SR_TMP3: tmp3 <= wd;
            SR_NMIM: nmim <= wd[0];
            SR_FCW: fcw <= (wd[15:0] & 16'h1f3f) | 16'h40;
            SR_FSW: begin
                fexc <= wd[5:0]; fsf <= wd[6]; fcc3 <= {wd[14], wd[10], wd[8]}; fc1 <= wd[9]; afst.top <= wd[13:11];
            end
            SR_FTW: for (int i = 0; i < 8; i++) afst.v[i] <= wd[2*i +: 2] != 2'b11;
            SR_FIP: fip <= wd;
            SR_FCS: fcs <= wd[15:0];
            SR_FDP: fdp <= wd;
            SR_FDS: fds <= wd[15:0];
            SR_FOP: fop <= wd[10:0];
            SR_FCLR: begin fexc <= 0; fsf <= 0; end
            SR_MSRHI: msrhiw <= wd;
            SR_DEBUG: dr6 <= dr6 | (wd & 32'he00f);
            SR_DLV: begin dlv <= 0; ist <= 0; irf <= 0; end
            SR_INHIB: if (done) begin inhib <= 2'b10; inht <= {wd[0], 1'b0}; end   // the writer ends in this clock
                      else begin inhib[0] <= 1; inht[0] <= wd[0]; end
            SR_V86SEG: for (int i = 0; i < 6; i++) begin
                seg[i].limit <= efl[17] ? 32'hffff : 32'hffffffff; seg[i].attr <= efl[17] ? 12'h0f3 : 12'h093; seg[i].nul <= 0;
            end
            SR_CPLO: for (int i = 0; i < 6; i++)
                if (i != 1 && i != 2 && !seg[i].nul && seg[i].attr[6:5] < wd[1:0] && !(seg[i].attr[3] && seg[i].attr[2])) begin
                    seg[i].sel <= 0; seg[i].nul <= 1; seg[i].attr <= 0;
                end
            SR_VOID: begin for (int i = 0; i < 6; i++) seg[i].nul <= 1; seg[S_LDT].nul <= 1; seg[S_LDT].attr <= 0; end
            default: ;
        endcase
        if (!rst_n || (we && wa == SR_INIT)) begin
            // INIT keeps the cache mode, the x87 state, SMBASE and the MSRs.
            cr0 <= rst_n ? (cr0 & 32'h60000000) | 32'h10 : 32'h60000010;
            cr2 <= 0; cr3 <= 0; cr4 <= 0; dr <= '0; dr6 <= 32'hffff0ff0; dr7 <= 32'h400; es <= 0; cpl <= 0;
            for (int i = 0; i < 13; i++) seg[i] <= '{16'b0, 32'b0, 32'hffff, ADATA, 1'b0};
            seg[S_CS] <= '{16'hf000, 32'hffff0000, 32'hffff, ADATA, 1'b0};
            seg[S_LDT] <= '{16'b0, 32'b0, 32'hffff, 12'h082, 1'b0};
            seg[S_TR] <= '{16'b0, 32'b0, 32'hffff, 12'h08b, 1'b0};
            tlbf <= 1; tlbg <= 1; linv <= 1; aeip <= 32'hfff0; eipw <= 1;
            dlv <= 0; ist <= 0; irf <= 0; nmim <= 0; inhib <= 0; inht <= 0; rfn <= 0; vec <= 0; err <= 0; eipo <= 0; haltq <= 0;
        end
        if (!rst_n) begin
            smbase <= 32'h30000; smm <= 0; {tmp0, tmp1, tmp2, tmp3} <= '0; {sminfo, ioeip, ioesi_q, ioecx_q, ioedi_q} <= '0;
            fcw <= 16'h40; fexc <= 0; fsf <= 0; fcc3 <= 0; fc1 <= 0; fip <= 0; fdp <= 0; fcs <= 0; fds <= 0; fop <= 0;
            afst.top <= 0; afst.v <= 8'hff; for (int i = 0; i < 8; i++) afst.map[i] <= 3'(i);
            msrhiw <= 0;
        end
    end
    logic unused;
    assign unused = &{1'b0, fx[13], ACODE[0]};
endmodule
