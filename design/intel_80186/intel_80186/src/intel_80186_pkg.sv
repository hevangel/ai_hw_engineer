`timescale 1ns / 1ps
// Shared architectural constants, PCB offsets, and bus status codes
// for the Intel 80186 / 80188 family (Intel 272430-002, 270500-008).
package intel_80186_pkg;
  /* verilator lint_off UNUSEDPARAM */

  // Interrupt vector numbers (Intel 270500-008 Table 4)
  localparam logic [7:0] VEC_DE   = 8'h00;  // Divide Error
  localparam logic [7:0] VEC_DB   = 8'h01;  // Single-Step
  localparam logic [7:0] VEC_NMI  = 8'h02;  // Non-Maskable Interrupt
  localparam logic [7:0] VEC_BP   = 8'h03;  // Breakpoint (INT3)
  localparam logic [7:0] VEC_OF   = 8'h04;  // Overflow (INTO)
  localparam logic [7:0] VEC_BR   = 8'h05;  // Array Bounds (BOUND)
  localparam logic [7:0] VEC_UD   = 8'h06;  // Unused Opcode
  localparam logic [7:0] VEC_NM   = 8'h07;  // ESC Opcode Trap
  localparam logic [7:0] VEC_T0   = 8'h08;  // Timer 0
  localparam logic [7:0] VEC_DMA0 = 8'h0A;  // DMA Channel 0
  localparam logic [7:0] VEC_DMA1 = 8'h0B;  // DMA Channel 1
  localparam logic [7:0] VEC_INT0 = 8'h0C;  // External INT0
  localparam logic [7:0] VEC_INT1 = 8'h0D;  // External INT1
  localparam logic [7:0] VEC_INT2 = 8'h0E;  // External INT2
  localparam logic [7:0] VEC_INT3 = 8'h0F;  // External INT3
  localparam logic [7:0] VEC_T1   = 8'h12;  // Timer 1
  localparam logic [7:0] VEC_T2   = 8'h13;  // Timer 2

  // PCB word-aligned byte offsets (offset[7:0], bit 0 ignored on word match)
  localparam logic [6:0] PCB_W_INTVEC  = 7'h10;  // 20h (Slave mode)
  localparam logic [6:0] PCB_W_EOI     = 7'h11;  // 22h
  localparam logic [6:0] PCB_W_POLL    = 7'h12;  // 24h
  localparam logic [6:0] PCB_W_POLLSTS = 7'h13;  // 26h
  localparam logic [6:0] PCB_W_IMASK   = 7'h14;  // 28h
  localparam logic [6:0] PCB_W_PRIMSK  = 7'h15;  // 2Ah
  localparam logic [6:0] PCB_W_INSERV  = 7'h16;  // 2Ch
  localparam logic [6:0] PCB_W_REQST   = 7'h17;  // 2Eh
  localparam logic [6:0] PCB_W_INTSTS  = 7'h18;  // 30h
  localparam logic [6:0] PCB_W_TCUCON  = 7'h19;  // 32h (T0INTCON in Slave)
  localparam logic [6:0] PCB_W_DMA0CON = 7'h1A;  // 34h
  localparam logic [6:0] PCB_W_DMA1CON = 7'h1B;  // 36h
  localparam logic [6:0] PCB_W_I0CON   = 7'h1C;  // 38h (T1INTCON in Slave)
  localparam logic [6:0] PCB_W_I1CON   = 7'h1D;  // 3Ah (T2INTCON in Slave)
  localparam logic [6:0] PCB_W_I2CON   = 7'h1E;  // 3Ch
  localparam logic [6:0] PCB_W_I3CON   = 7'h1F;  // 3Eh

  localparam logic [6:0] PCB_W_T0CNT   = 7'h28;  // 50h
  localparam logic [6:0] PCB_W_T0CMPA  = 7'h29;  // 52h
  localparam logic [6:0] PCB_W_T0CMPB  = 7'h2A;  // 54h
  localparam logic [6:0] PCB_W_T0CON   = 7'h2B;  // 56h
  localparam logic [6:0] PCB_W_T1CNT   = 7'h2C;  // 58h
  localparam logic [6:0] PCB_W_T1CMPA  = 7'h2D;  // 5Ah
  localparam logic [6:0] PCB_W_T1CMPB  = 7'h2E;  // 5Ch
  localparam logic [6:0] PCB_W_T1CON   = 7'h2F;  // 5Eh
  localparam logic [6:0] PCB_W_T2CNT   = 7'h30;  // 60h
  localparam logic [6:0] PCB_W_T2CMPA  = 7'h31;  // 62h
  localparam logic [6:0] PCB_W_T2CON   = 7'h33;  // 66h

  localparam logic [6:0] PCB_W_UMCS    = 7'h50;  // A0h
  localparam logic [6:0] PCB_W_LMCS    = 7'h51;  // A2h
  localparam logic [6:0] PCB_W_PACS    = 7'h52;  // A4h
  localparam logic [6:0] PCB_W_MMCS    = 7'h53;  // A6h
  localparam logic [6:0] PCB_W_MPCS    = 7'h54;  // A8h

  localparam logic [6:0] PCB_W_D0SRCL  = 7'h60;  // C0h
  localparam logic [6:0] PCB_W_D0SRCH  = 7'h61;  // C2h
  localparam logic [6:0] PCB_W_D0DSTL  = 7'h62;  // C4h
  localparam logic [6:0] PCB_W_D0DSTH  = 7'h63;  // C6h
  localparam logic [6:0] PCB_W_D0TC    = 7'h64;  // C8h
  localparam logic [6:0] PCB_W_D0CON   = 7'h65;  // CAh
  localparam logic [6:0] PCB_W_D1SRCL  = 7'h68;  // D0h
  localparam logic [6:0] PCB_W_D1SRCH  = 7'h69;  // D2h
  localparam logic [6:0] PCB_W_D1DSTL  = 7'h6A;  // D4h
  localparam logic [6:0] PCB_W_D1DSTH  = 7'h6B;  // D6h
  localparam logic [6:0] PCB_W_D1TC    = 7'h6C;  // D8h
  localparam logic [6:0] PCB_W_D1CON   = 7'h6D;  // DAh

  localparam logic [6:0] PCB_W_RELREG  = 7'h7F;  // FEh

  // Reset constants
  localparam logic [15:0] RST_FLAGS  = 16'hF002;
  localparam logic [15:0] RST_RELREG = 16'h20FF;
  localparam logic [15:0] RST_UMCS   = 16'hFFFB;

  // S2:S0 bus cycle status encodings (Intel 272430-002 Table 1)
  localparam logic [2:0] STAT_INTA    = 3'b000;
  localparam logic [2:0] STAT_IO_RD   = 3'b001;
  localparam logic [2:0] STAT_IO_WR   = 3'b010;
  localparam logic [2:0] STAT_HALT    = 3'b011;
  localparam logic [2:0] STAT_FETCH   = 3'b100;
  localparam logic [2:0] STAT_MEM_RD  = 3'b101;
  localparam logic [2:0] STAT_MEM_WR  = 3'b110;
  localparam logic [2:0] STAT_PASSIVE = 3'b111;

  // Queue status encodings
  localparam logic [1:0] QS_NOP   = 2'b00;
  localparam logic [1:0] QS_FIRST = 2'b01;
  localparam logic [1:0] QS_EMPTY = 2'b10;
  localparam logic [1:0] QS_SUBSQ = 2'b11;

endpackage
