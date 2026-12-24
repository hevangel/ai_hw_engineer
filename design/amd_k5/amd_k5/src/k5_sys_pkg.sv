// Numbers shared by the microcode assembler (scripts/k5_uasm.py reads this
// file) and the RTL: special registers, protection checks, actions and
// sequencer conditions.
package k5_sys_pkg;
    // Special registers (B_RDSR, B_WRSR). A number with an index n selects
    // segment register or table n of k5_pkg (S_ES ... S_TR, 12: S_TMP).
    localparam logic [7:0]
        SR_CR0 = 8'h00, SR_CR2 = 8'h02, SR_CR3 = 8'h03, SR_CR4 = 8'h04,
        SR_DR0 = 8'h08, SR_DR1 = 8'h09, SR_DR2 = 8'h0a, SR_DR3 = 8'h0b, SR_DR6 = 8'h0e, SR_DR7 = 8'h0f,
        SR_SEL = 8'h10,       // +n selector (write: selector only)
        SR_BASE = 8'h20,      // +n
        SR_LIMIT = 8'h30,     // +n
        SR_ATTR = 8'h40,      // +n attributes, bits 11:0
        SR_DLO = 8'h50,       // +n write descriptor bits 31:0
        SR_DHI = 8'h60,       // +n write descriptor bits 63:32 (after DLO)
        SR_RSEG = 8'h70,      // +n write selector with base = 16 * selector
        SR_NUL = 8'h80,       // +n write a null selector
        SR_EFL = 8'h90,       // EFLAGS (system bits on writes)
        SR_EFLC = 8'h91,      // write: clear the given bits
        SR_EFLS = 8'h92,      // write: set the given bits
        SR_EIP = 8'h93,       // architectural EIP; write: next instruction
        SR_NEIP = 8'h94,      // EIP after the current instruction
        SR_CPL = 8'h95,
        SR_VEC = 8'h96, SR_ERR = 8'h97, SR_IST = 8'h98,      // event being delivered
        SR_SMBASE = 8'h99, SR_TMP0 = 8'h9a, SR_TMP1 = 8'h9b, SR_TMP2 = 8'h9c, SR_TMP3 = 8'h9d,
        SR_NMIM = 8'h9e,      // NMI mask
        SR_SMINFO = 8'h9f,    // I/O trap dword of the last I/O instruction
        SR_IOEIP = 8'ha0, SR_IOESI = 8'ha1, SR_IOECX = 8'ha2, SR_IOEDI = 8'ha3,
        SR_HALTED = 8'ha4,    // SMI interrupted the halt state
        SR_FCW = 8'ha8, SR_FSW = 8'ha9, SR_FTW = 8'haa, SR_FIP = 8'hab, SR_FCS = 8'hac, SR_FDP = 8'had, SR_FDS = 8'hae, SR_FOP = 8'haf,
        SR_MSRLO = 8'hb0, SR_MSRHI = 8'hb1, SR_TSCLO = 8'hb2, SR_TSCHI = 8'hb3, SR_CPUID = 8'hb4,
        SR_DEBUG = 8'hb5,     // write: set bits of DR6
        SR_DLV = 8'hb6,       // write: delivery of the event is complete
        SR_FCLR = 8'hb7,      // write: clear the x87 exception flags
        SR_INHIB = 8'hb8,     // write: hold off interrupts for one instruction
        SR_EIPO = 8'hb9,      // EIP of the instruction the event interrupted
        SR_V86SEG = 8'hba,    // write: V86 limits and attributes for all segments
        SR_CPLO = 8'hbb,      // write: outer CPL, voids data segments with a lower DPL
        SR_INIT = 8'hbc,      // write: INIT values of the system registers
        SR_VOID = 8'hbd;      // write: void all segment descriptors and the LDT (task switch)

    // Protection checks (B_CHK): imm[4:0] kind, imm[12:8] vector
    localparam logic [4:0]
        K_PM = 0,       // #UD outside protected mode
        K_CPL0 = 1,     // #GP(0) unless CPL = 0
        K_IOPL = 2,     // #GP(0) if CPL > IOPL
        K_V86I = 3,     // #GP(0) in V86 mode with IOPL < 3
        K_NUL = 4,      // null selector in A: vector(0)
        K_DATA = 5,     // A descriptor high, B selector: DS, ES, FS, GS load
        K_SS = 6,       // B[17:16] = CPL
        K_CODEJ = 7,    // direct far JMP and CALL
        K_CODER = 8,    // RET, IRET
        K_CODEG = 9,    // through a gate
        K_GATE = 10,    // call or task gate: DPL and present
        K_IDT = 11,     // A gate high, B vector: type and present
        K_IDTS = 12,    // same with the DPL check of INT n
        K_TSS = 13,     // available TSS: type, GDT, present
        K_LDT = 14,     // LDT descriptor
        K_LIM = 15,     // A > B: vector(0)
        K_NZ = 16,      // A != 0: vector(B)
        K_Z = 17,       // A == 0: vector(B)
        K_IDTL = 18,    // A vector beyond the IDT limit
        K_TSSB = 19,    // busy TSS (IRET with NT)
        K_CR = 20,      // A new CR0 value: #GP(0) on invalid combinations
        K_CODET = 21,   // CS of a task switch: B[17:16] = CPL
        K_TSSD = 22,    // TSS or task gate reached by JMP or CALL: DPL
        K_FPE = 23,     // pending unmasked x87 exception
        K_CSLIM = 24,   // A beyond the CS limit: #GP(0)
        K_SEG = 25,     // #UD for segment register numbers 6 and 7
        K_SEGW = 26,    // ... and for CS
        K_DR = 27,      // debug register access: #UD on DR4/DR5 with CR4.DE, #DB on DR7.GD
        K_TSC = 28;     // RDTSC allowed

    // Actions performed once all earlier ROPs are retired (B_ACT)
    localparam logic [4:0]
        AC_INVD = 0, AC_WBINVD = 1, AC_INVLPG = 2, AC_INTA = 3, AC_HALT = 4, AC_SHUT = 5, AC_FACK = 6, AC_DRAIN = 7,
        AC_SMION = 8, AC_SMIOFF = 9, AC_RDMSR = 10, AC_WRMSR = 11, AC_BIST = 12, AC_BTM = 13, AC_STOP = 14, AC_PROBE = 15;

    // Sequencer conditions; bit 5 inverts
    localparam logic [5:0]
        SC_ALWAYS = 0, SC_PM = 1, SC_VM = 2, SC_PE = 3, SC_OSZ = 4, SC_ASZ = 5, SC_SSB = 6, SC_MEM = 7,
        SC_REPE = 8, SC_REPNE = 9, SC_REP = 10, SC_OP0 = 11, SC_OP1 = 12, SC_OP3 = 13, SC_IOCHK = 14, SC_TSS32 = 15,
        SC_CPL3 = 16, SC_TMPB = 17, SC_CPL0 = 18, SC_BESP = 19, SC_M4 = 20, SC_M5 = 21, SC_IOPL3 = 22, SC_VME = 23,
        SC_PVI = 24, SC_NT = 25, SC_LOCK = 26, SC_PG = 27, SC_IFOK = 28, SC_SXSS = 29, SC_FE = 30, SC_SMM = 31;
endpackage
