`timescale 1ns/1ps
// Parameterized Intel MCS-51 Microcontroller Core (8051 / 8031 / 8052).
// Harvard architecture with Boolean bit-addressable ALU, full SFR map,
// Timers 0/1 (Modes 0/1/2), UART (SCON/SBUF), and two-level interrupts.
//
// In external program memory mode (EXT_ROM=1, i.e. 8031), pmem_addr_o/pmem_rdata_i
// supply 1..3 byte instructions via an internal fetch FSM.
module intel_8051_core #(
    parameter int RAM_BYTES = 128,
    parameter bit EXT_ROM   = 1'b1
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clk_en,
    // External program memory (16-bit Harvard bus)
    output logic [15:0] pmem_addr_o,
    input  logic [7:0]  pmem_rdata_i,
    output logic        psen_n_o,
    // External data memory (MOVX)
    output logic [15:0] xram_addr_o,
    output logic [7:0]  xram_wdata_o,
    input  logic [7:0]  xram_rdata_i,
    output logic        rd_n_o,
    output logic        wr_n_o,
    // Ports & external interrupts
    input  logic [7:0]  p0_i, p1_i, p2_i, p3_i,
    output logic [7:0]  p0_o, p1_o, p2_o, p3_o,
    // UART interface
    input  logic        rx_valid_i,
    input  logic [7:0]  rx_data_i,
    output logic        tx_valid_o,
    output logic [7:0]  tx_data_o,
    // Observability
    output logic [15:0] pc_o,
    output logic [15:0] dptr_o,
    output logic [7:0]  acc_o,
    output logic [7:0]  b_o,
    output logic [7:0]  psw_o,
    output logic [7:0]  sp_o,
    output logic [7:0]  ie_o,
    output logic [7:0]  tcon_o,
    output logic [7:0]  scon_o,
    output logic        retire_o
);
  localparam int RAM_AW = (RAM_BYTES > 128) ? 8 : 7;

  // Internal RAM (IRAM 00h..7Fh or FFh on 8052)
  logic [7:0] iram [0:RAM_BYTES-1];

  // Architectural & SFR registers
  logic [15:0] pc;
  logic [7:0]  acc, b_reg, psw, sp, dpl, dph, pcon;
  logic [7:0]  tcon, tmod, tl0, tl1, th0, th1;
  logic [7:0]  p0_q, p1_q, p2_q, p3_q;
  logic [7:0]  scon, sbuf_rx, ie, ip;
  logic [7:0]  t2con, rcap2l, rcap2h, tl2, th2;
  logic [1:0]  irq_level; // 0=none, 1=low, 2=high

  // Instruction fetch buffer (up to 3 bytes)
  typedef enum logic [1:0] { F_OP, F_B1, F_B2, F_EXEC } fstate_t;
  fstate_t fstate;
  logic [7:0] b0, b1, b2;
  logic [15:0] next_pc;

  // External INT0#/INT1# edge detection
  logic int0_prev, int1_prev;

  // Parity flag (even parity of ACC)
  always_comb begin
    psw_o = {psw[7:1], ^acc};
  end

  assign pc_o   = pc;
  assign dptr_o = {dph, dpl};
  assign acc_o  = acc;
  assign b_o    = b_reg;
  assign sp_o   = sp;
  assign ie_o   = ie;
  assign tcon_o = tcon;
  assign scon_o = scon;
  assign p0_o   = p0_q;
  assign p1_o   = p1_q;
  assign p2_o   = p2_q;
  assign p3_o   = p3_q;

  assign psen_n_o = !EXT_ROM;

  // Instruction length helper (1, 2, or 3 bytes)
  function automatic logic [1:0] instr_len(input logic [7:0] op);
    case (op)
      // 3-byte instructions
      8'h02, 8'h12, 8'h10, 8'h20, 8'h30,
      8'h43, 8'h53, 8'h63, 8'h75, 8'h85, 8'h90,
      8'hB4, 8'hB5, 8'hB6, 8'hB7,
      8'hB8, 8'hB9, 8'hBA, 8'hBB, 8'hBC, 8'hBD, 8'hBE, 8'hBF,
      8'hD5: instr_len = 2'd3;
      // 2-byte instructions
      8'h01, 8'h11, 8'h21, 8'h31, 8'h41, 8'h51, 8'h61, 8'h71,
      8'h81, 8'h91, 8'hA1, 8'hB1, 8'hC1, 8'hD1, 8'hE1, 8'hF1,
      8'h05, 8'h15, 8'h24, 8'h25, 8'h34, 8'h35, 8'h40, 8'h42,
      8'h44, 8'h45, 8'h50, 8'h52, 8'h54, 8'h55, 8'h60, 8'h62,
      8'h64, 8'h65, 8'h70, 8'h72, 8'h74, 8'h76, 8'h77,
      8'h78, 8'h79, 8'h7A, 8'h7B, 8'h7C, 8'h7D, 8'h7E, 8'h7F,
      8'h80, 8'h82, 8'h86, 8'h87, 8'h88, 8'h89, 8'h8A, 8'h8B,
      8'h8C, 8'h8D, 8'h8E, 8'h8F, 8'h92, 8'h94, 8'h95,
      8'hA0, 8'hA2, 8'hA6, 8'hA7, 8'hA8, 8'hA9, 8'hAA, 8'hAB,
      8'hAC, 8'hAD, 8'hAE, 8'hAF, 8'hB0, 8'hB2, 8'hB3,
      8'hC0, 8'hC2, 8'hC5, 8'hD0, 8'hD2, 8'hD8, 8'hD9, 8'hDA,
      8'hDB, 8'hDC, 8'hDD, 8'hDE, 8'hDF, 8'hE5, 8'hF5: instr_len = 2'd2;
      default: instr_len = 2'd1;
    endcase
  endfunction

  // SFR / direct RAM read helper
  function automatic logic [7:0] rd_direct(input logic [7:0] addr);
    if (!addr[7]) rd_direct = iram[addr[RAM_AW-1:0]];
    else case (addr)
      8'h80: rd_direct = p0_i & p0_q;
      8'h81: rd_direct = sp;
      8'h82: rd_direct = dpl;
      8'h83: rd_direct = dph;
      8'h87: rd_direct = pcon;
      8'h88: rd_direct = tcon;
      8'h89: rd_direct = tmod;
      8'h8A: rd_direct = tl0;
      8'h8B: rd_direct = tl1;
      8'h8C: rd_direct = th0;
      8'h8D: rd_direct = th1;
      8'h90: rd_direct = p1_i & p1_q;
      8'h98: rd_direct = scon;
      8'h99: rd_direct = sbuf_rx;
      8'hA0: rd_direct = p2_i & p2_q;
      8'hA8: rd_direct = ie;
      8'hB0: rd_direct = p3_i & p3_q;
      8'hB8: rd_direct = ip;
      8'hC8: rd_direct = t2con;
      8'hCA: rd_direct = rcap2l;
      8'hCB: rd_direct = rcap2h;
      8'hCC: rd_direct = tl2;
      8'hCD: rd_direct = th2;
      8'hD0: rd_direct = psw_o;
      8'hE0: rd_direct = acc;
      8'hF0: rd_direct = b_reg;
      default: rd_direct = 8'hFF;
    endcase
  endfunction

  // Boolean bit read helper
  function automatic logic rd_bit(input logic [7:0] ba);
    logic [7:0] byte_val;
    if (!ba[7]) byte_val = iram[RAM_AW'(8'h20 + {4'd0, ba[6:3]})];
    else        byte_val = rd_direct({ba[7:3], 3'b000});
    rd_bit = byte_val[ba[2:0]];
  endfunction

  // Register bank address
  function automatic logic [RAM_AW-1:0] rn_addr(input logic [2:0] n);
    rn_addr = RAM_AW'({3'b000, psw[4:3], n});
  endfunction

  // Write direct task
  task automatic wr_direct(input logic [7:0] addr, input logic [7:0] val);
    if (!addr[7]) iram[addr[RAM_AW-1:0]] <= val;
    else case (addr)
      8'h80: p0_q   <= val;
      8'h81: sp     <= val;
      8'h82: dpl    <= val;
      8'h83: dph    <= val;
      8'h87: pcon   <= val;
      8'h88: tcon   <= val;
      8'h89: tmod   <= val;
      8'h8A: tl0    <= val;
      8'h8B: tl1    <= val;
      8'h8C: th0    <= val;
      8'h8D: th1    <= val;
      8'h90: p1_q   <= val;
      8'h98: scon   <= val;
      8'h99: begin
        tx_data_o  <= val;
        tx_valid_o <= 1'b1;
        scon[1]    <= 1'b1; // TI
      end
      8'hA0: p2_q   <= val;
      8'hA8: ie     <= val;
      8'hB0: p3_q   <= val;
      8'hB8: ip     <= val;
      8'hC8: t2con  <= val;
      8'hCA: rcap2l <= val;
      8'hCB: rcap2h <= val;
      8'hCC: tl2    <= val;
      8'hCD: th2    <= val;
      8'hD0: psw    <= val;
      8'hE0: acc    <= val;
      8'hF0: b_reg  <= val;
      default: ;
    endcase
  endtask

  task automatic wr_bit(input logic [7:0] ba, input logic val);
    logic [7:0] cur_b, nxt_b, baddr;
    if (!ba[7]) begin
      baddr = 8'h20 + {4'd0, ba[6:3]};
      cur_b = iram[baddr[RAM_AW-1:0]];
      nxt_b = cur_b;
      nxt_b[ba[2:0]] = val;
      iram[baddr[RAM_AW-1:0]] <= nxt_b;
    end else begin
      baddr = {ba[7:3], 3'b000};
      cur_b = rd_direct(baddr);
      nxt_b = cur_b;
      nxt_b[ba[2:0]] = val;
      wr_direct(baddr, nxt_b);
    end
  endtask

  // External memory bus mux
  logic movc_dp, movc_pc, movx_rd_dptr, movx_wr_dptr;
  assign movc_dp      = (fstate == F_EXEC) && (b0 == 8'h93);
  assign movc_pc      = (fstate == F_EXEC) && (b0 == 8'h83);
  assign movx_rd_dptr = (fstate == F_EXEC) && (b0 == 8'hE0);
  assign movx_wr_dptr = (fstate == F_EXEC) && (b0 == 8'hF0);

  always_comb begin
    if (movc_dp)      pmem_addr_o = {dph, dpl} + {8'd0, acc};
    else if (movc_pc) pmem_addr_o = (pc + 16'd1) + {8'd0, acc};
    else              pmem_addr_o = pc;

    xram_addr_o  = {dph, dpl};
    xram_wdata_o = acc;
    rd_n_o       = !(clk_en && movx_rd_dptr);
    wr_n_o       = !(clk_en && movx_wr_dptr);
    next_pc      = pc + 16'd1;
  end

  // Helper add/sub/mul/div/da signals
  logic [8:0]  add9, sub9;
  logic [4:0]  add_lo, sub_lo;
  logic [15:0] mul16;
  logic [7:0]  da_corr, da_res;
  logic        da_cy;
  logic [7:0]  src_val;

  always_comb begin
    src_val = 8'd0;
    if (b0 >= 8'h28 && b0 <= 8'h2F)      src_val = iram[rn_addr(b0[2:0])];
    else if (b0 >= 8'h38 && b0 <= 8'h3F) src_val = iram[rn_addr(b0[2:0])];
    else if (b0 >= 8'h98 && b0 <= 8'h9F) src_val = iram[rn_addr(b0[2:0])];
    else if (b0 == 8'h25 || b0 == 8'h35 || b0 == 8'h95) src_val = rd_direct(b1);
    else if (b0 == 8'h24 || b0 == 8'h34 || b0 == 8'h94) src_val = b1;
    else if (b0 == 8'h26 || b0 == 8'h27 || b0 == 8'h36 || b0 == 8'h37 || b0 == 8'h96 || b0 == 8'h97)
      src_val = iram[RAM_AW'(iram[rn_addr({2'b00, b0[0]})])];

    add9   = {1'b0, acc} + {1'b0, src_val} + 9'((b0[7:4] == 4'h3) && psw[7]);
    add_lo = {1'b0, acc[3:0]} + {1'b0, src_val[3:0]} + 5'((b0[7:4] == 4'h3) && psw[7]);
    sub9   = {1'b0, acc} - {1'b0, src_val} - 9'(psw[7]);
    sub_lo = {1'b0, acc[3:0]} - {1'b0, src_val[3:0]} - 5'(psw[7]);
    mul16  = acc * b_reg;

    da_corr = 8'd0;
    da_cy   = psw[7];
    if (psw[6] || acc[3:0] > 4'd9) da_corr = 8'h06;
    if (psw[7] || acc[7:4] > 4'd9 || (acc[7:4] == 4'd9 && acc[3:0] > 4'd9 && !psw[6]) ||
        (({1'b0, acc} + {1'b0, da_corr}) > 9'h0FF)) begin
      da_corr = da_corr | 8'h60;
      da_cy   = 1'b1;
    end
    da_res = acc + da_corr;
  end

  // Pending interrupt selection (fixed tie-break: INT0 > TF0 > INT1 > TF1 > UART)
  logic       irq_fire;
  logic [15:0] irq_vec;
  logic [1:0]  irq_pri;
  logic [4:0]  irq_mask;
  assign irq_mask = {scon[0] | scon[1], tcon[7], tcon[3], tcon[5], tcon[1]} & ie[4:0];

  always_comb begin
    irq_fire = 1'b0; irq_vec = 16'h0000; irq_pri = 2'd0;
    if (ie[7]) begin
      // High priority first
      if (irq_level < 2'd2) begin
        if (irq_mask[0] && ip[0])      begin irq_fire = 1'b1; irq_vec = 16'h0003; irq_pri = 2'd2; end
        else if (irq_mask[1] && ip[1]) begin irq_fire = 1'b1; irq_vec = 16'h000B; irq_pri = 2'd2; end
        else if (irq_mask[2] && ip[2]) begin irq_fire = 1'b1; irq_vec = 16'h0013; irq_pri = 2'd2; end
        else if (irq_mask[3] && ip[3]) begin irq_fire = 1'b1; irq_vec = 16'h001B; irq_pri = 2'd2; end
        else if (irq_mask[4] && ip[4]) begin irq_fire = 1'b1; irq_vec = 16'h0023; irq_pri = 2'd2; end
      end
      // Low priority
      if (!irq_fire && irq_level == 2'd0) begin
        if (irq_mask[0])      begin irq_fire = 1'b1; irq_vec = 16'h0003; irq_pri = 2'd1; end
        else if (irq_mask[1]) begin irq_fire = 1'b1; irq_vec = 16'h000B; irq_pri = 2'd1; end
        else if (irq_mask[2]) begin irq_fire = 1'b1; irq_vec = 16'h0013; irq_pri = 2'd1; end
        else if (irq_mask[3]) begin irq_fire = 1'b1; irq_vec = 16'h001B; irq_pri = 2'd1; end
        else if (irq_mask[4]) begin irq_fire = 1'b1; irq_vec = 16'h0023; irq_pri = 2'd1; end
      end
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pc         <= 16'h0000;
      acc        <= 8'h00;
      b_reg      <= 8'h00;
      psw        <= 8'h00;
      sp         <= 8'h07;
      dpl        <= 8'h00;
      dph        <= 8'h00;
      pcon       <= 8'h00;
      tcon       <= 8'h00;
      tmod       <= 8'h00;
      tl0        <= 8'h00;
      tl1        <= 8'h00;
      th0        <= 8'h00;
      th1        <= 8'h00;
      p0_q       <= 8'hFF;
      p1_q       <= 8'hFF;
      p2_q       <= 8'hFF;
      p3_q       <= 8'hFF;
      scon       <= 8'h00;
      sbuf_rx    <= 8'h00;
      ie         <= 8'h00;
      ip         <= 8'h00;
      t2con      <= 8'h00;
      rcap2l     <= 8'h00;
      rcap2h     <= 8'h00;
      tl2        <= 8'h00;
      th2        <= 8'h00;
      irq_level  <= 2'd0;
      fstate     <= F_OP;
      b0         <= 8'h00;
      b1         <= 8'h00;
      b2         <= 8'h00;
      tx_valid_o <= 1'b0;
      tx_data_o  <= 8'h00;
      int0_prev  <= 1'b1;
      int1_prev  <= 1'b1;
      retire_o   <= 1'b0;
      for (int i = 0; i < RAM_BYTES; i++) iram[i] <= 8'h00;
    end else if (clk_en) begin
      retire_o   <= 1'b0;
      tx_valid_o <= 1'b0;
      int0_prev  <= p3_i[2];
      int1_prev  <= p3_i[3];

      // External interrupt sampling (edge if ITx=1, level if ITx=0)
      if (tcon[0] ? (int0_prev && !p3_i[2]) : !p3_i[2]) tcon[1] <= 1'b1;
      if (tcon[2] ? (int1_prev && !p3_i[3]) : !p3_i[3]) tcon[3] <= 1'b1;

      // UART receive
      if (rx_valid_i) begin
        sbuf_rx <= rx_data_i;
        scon[0] <= 1'b1; // RI
      end

      // Timer 0 (TR0 = TCON.4)
      if (tcon[4]) begin
        case (tmod[1:0])
          2'd0: begin // Mode 0: 13-bit
            if (tl0[4:0] == 5'd31) begin
              tl0[4:0] <= 5'd0;
              th0 <= th0 + 8'd1;
              if (th0 == 8'hFF) tcon[5] <= 1'b1;
            end else tl0[4:0] <= tl0[4:0] + 5'd1;
          end
          2'd1: begin // Mode 1: 16-bit
            if (tl0 == 8'hFF) begin
              tl0 <= 8'h00;
              th0 <= th0 + 8'd1;
              if (th0 == 8'hFF) tcon[5] <= 1'b1;
            end else tl0 <= tl0 + 8'd1;
          end
          2'd2: begin // Mode 2: 8-bit auto-reload
            if (tl0 == 8'hFF) begin tl0 <= th0; tcon[5] <= 1'b1; end
            else tl0 <= tl0 + 8'd1;
          end
          default: ;
        endcase
      end

      // Timer 1 (TR1 = TCON.6)
      if (tcon[6]) begin
        case (tmod[5:4])
          2'd0: begin
            if (tl1[4:0] == 5'd31) begin
              tl1[4:0] <= 5'd0;
              th1 <= th1 + 8'd1;
              if (th1 == 8'hFF) tcon[7] <= 1'b1;
            end else tl1[4:0] <= tl1[4:0] + 5'd1;
          end
          2'd1: begin
            if (tl1 == 8'hFF) begin
              tl1 <= 8'h00;
              th1 <= th1 + 8'd1;
              if (th1 == 8'hFF) tcon[7] <= 1'b1;
            end else tl1 <= tl1 + 8'd1;
          end
          2'd2: begin
            if (tl1 == 8'hFF) begin tl1 <= th1; tcon[7] <= 1'b1; end
            else tl1 <= tl1 + 8'd1;
          end
          default: ;
        endcase
      end

      // Fetch / Interrupt / Execute FSM
      case (fstate)
        F_OP: begin
          if (irq_fire) begin
            iram[RAM_AW'(sp + 8'd1)] <= pc[7:0];
            iram[RAM_AW'(sp + 8'd2)] <= pc[15:8];
            sp <= sp + 8'd2;
            pc <= irq_vec;
            irq_level <= irq_pri;
            if (irq_vec == 16'h000B) tcon[5] <= 1'b0;
            if (irq_vec == 16'h001B) tcon[7] <= 1'b0;
            if (irq_vec == 16'h0003 && tcon[0]) tcon[1] <= 1'b0;
            if (irq_vec == 16'h0013 && tcon[2]) tcon[3] <= 1'b0;
          end else begin
            b0 <= pmem_rdata_i;
            pc <= next_pc;
            fstate <= (instr_len(pmem_rdata_i) == 2'd1) ? F_EXEC : F_B1;
          end
        end
        F_B1: begin
          b1 <= pmem_rdata_i;
          pc <= next_pc;
          fstate <= (instr_len(b0) == 2'd2) ? F_EXEC : F_B2;
        end
        F_B2: begin
          b2 <= pmem_rdata_i;
          pc <= next_pc;
          fstate <= F_EXEC;
        end
        F_EXEC: begin
          fstate   <= F_OP;
          retire_o <= 1'b1;
          case (b0)
            8'h00: ; // NOP
            8'h02: pc <= {b1, b2}; // LJMP addr16
            8'h03: acc <= {acc[0], acc[7:1]}; // RR A
            8'h04: acc <= acc + 8'd1; // INC A
            8'h05: wr_direct(b1, rd_direct(b1) + 8'd1); // INC direct
            8'h12: begin // LCALL addr16
              iram[RAM_AW'(sp + 8'd1)] <= pc[7:0];
              iram[RAM_AW'(sp + 8'd2)] <= pc[15:8];
              sp <= sp + 8'd2;
              pc <= {b1, b2};
            end
            8'h13: {psw[7], acc} <= {acc[0], psw[7], acc[7:1]}; // RRC A
            8'h14: acc <= acc - 8'd1; // DEC A
            8'h15: wr_direct(b1, rd_direct(b1) - 8'd1); // DEC direct
            8'h22: begin // RET
              pc <= {iram[RAM_AW'(sp)], iram[RAM_AW'(sp - 8'd1)]};
              sp <= sp - 8'd2;
            end
            8'h23: acc <= {acc[6:0], acc[7]}; // RL A
            8'h24, 8'h25, 8'h26, 8'h27, 8'h28, 8'h29, 8'h2A, 8'h2B,
            8'h2C, 8'h2D, 8'h2E, 8'h2F: begin // ADD A, ...
              acc    <= add9[7:0];
              psw[7] <= add9[8];
              psw[6] <= add_lo[4];
              psw[2] <= (acc[7] == src_val[7]) && (add9[7] != acc[7]);
            end
            8'h32: begin // RETI
              pc <= {iram[RAM_AW'(sp)], iram[RAM_AW'(sp - 8'd1)]};
              sp <= sp - 8'd2;
              irq_level <= (irq_level == 2'd2) ? 2'd0 : 2'd0;
            end
            8'h33: {psw[7], acc} <= {acc, psw[7]}; // RLC A
            8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39, 8'h3A, 8'h3B,
            8'h3C, 8'h3D, 8'h3E, 8'h3F: begin // ADDC A, ...
              acc    <= add9[7:0];
              psw[7] <= add9[8];
              psw[6] <= add_lo[4];
              psw[2] <= (acc[7] == src_val[7]) && (add9[7] != acc[7]);
            end
            8'h40: if (psw[7])  pc <= pc + {{8{b1[7]}}, b1}; // JC rel
            8'h50: if (!psw[7]) pc <= pc + {{8{b1[7]}}, b1}; // JNC rel
            8'h60: if (acc == 8'd0) pc <= pc + {{8{b1[7]}}, b1}; // JZ rel
            8'h70: if (acc != 8'd0) pc <= pc + {{8{b1[7]}}, b1}; // JNZ rel
            8'h80: pc <= pc + {{8{b1[7]}}, b1}; // SJMP rel
            8'h43: wr_direct(b1, rd_direct(b1) | b2); // ORL direct, #imm
            8'h44: acc <= acc | b1; // ORL A, #imm
            8'h45: acc <= acc | rd_direct(b1); // ORL A, direct
            8'h53: wr_direct(b1, rd_direct(b1) & b2); // ANL direct, #imm
            8'h54: acc <= acc & b1; // ANL A, #imm
            8'h55: acc <= acc & rd_direct(b1); // ANL A, direct
            8'h63: wr_direct(b1, rd_direct(b1) ^ b2); // XRL direct, #imm
            8'h64: acc <= acc ^ b1; // XRL A, #imm
            8'h65: acc <= acc ^ rd_direct(b1); // XRL A, direct
            8'h72: psw[7] <= psw[7] | rd_bit(b1);  // ORL C, bit
            8'h82: psw[7] <= psw[7] & rd_bit(b1);  // ANL C, bit
            8'h92: wr_bit(b1, psw[7]);             // MOV bit, C
            8'hA0: psw[7] <= psw[7] | !rd_bit(b1); // ORL C, /bit
            8'hB0: psw[7] <= psw[7] & !rd_bit(b1); // ANL C, /bit
            8'hA2: psw[7] <= rd_bit(b1);           // MOV C, bit
            8'hB2: wr_bit(b1, !rd_bit(b1));        // CPL bit
            8'hB3: psw[7] <= !psw[7];              // CPL C
            8'hC2: wr_bit(b1, 1'b0);               // CLR bit
            8'hC3: psw[7] <= 1'b0;                 // CLR C
            8'hD2: wr_bit(b1, 1'b1);               // SETB bit
            8'hD3: psw[7] <= 1'b1;                 // SETB C
            8'h10: if (rd_bit(b1))  begin wr_bit(b1, 1'b0); pc <= pc + {{8{b2[7]}}, b2}; end // JBC
            8'h20: if (rd_bit(b1))  pc <= pc + {{8{b2[7]}}, b2}; // JB
            8'h30: if (!rd_bit(b1)) pc <= pc + {{8{b2[7]}}, b2}; // JNB
            8'h73: pc <= {dph, dpl} + {8'd0, acc}; // JMP @A+DPTR
            8'h74: acc <= b1; // MOV A, #imm
            8'h75: wr_direct(b1, b2); // MOV direct, #imm
            8'h83, 8'h93: acc <= pmem_rdata_i; // MOVC A, @A+PC / @A+DPTR
            8'h84: begin // DIV AB
              if (b_reg == 8'd0) psw[2] <= 1'b1;
              else begin
                acc    <= acc / b_reg;
                b_reg  <= acc % b_reg;
                psw[2] <= 1'b0;
              end
              psw[7] <= 1'b0;
            end
            8'h85: wr_direct(b2, rd_direct(b1)); // MOV dst, src (85h src dst)
            8'h90: begin dph <= b1; dpl <= b2; end // MOV DPTR, #imm16
            8'h94, 8'h95, 8'h96, 8'h97, 8'h98, 8'h99, 8'h9A, 8'h9B,
            8'h9C, 8'h9D, 8'h9E, 8'h9F: begin // SUBB A, ...
              acc    <= sub9[7:0];
              psw[7] <= sub9[8];
              psw[6] <= sub_lo[4];
              psw[2] <= (acc[7] != src_val[7]) && (sub9[7] != acc[7]);
            end
            8'hA3: {dph, dpl} <= {dph, dpl} + 16'd1; // INC DPTR
            8'hA4: begin // MUL AB
              acc    <= mul16[7:0];
              b_reg  <= mul16[15:8];
              psw[7] <= 1'b0;
              psw[2] <= (mul16[15:8] != 8'd0);
            end
            8'hB4: begin // CJNE A, #imm, rel
              if (acc != b1) pc <= pc + {{8{b2[7]}}, b2};
              psw[7] <= (acc < b1);
            end
            8'hC0: begin iram[RAM_AW'(sp + 8'd1)] <= rd_direct(b1); sp <= sp + 8'd1; end // PUSH
            8'hD0: begin wr_direct(b1, iram[RAM_AW'(sp)]); sp <= sp - 8'd1; end // POP
            8'hC4: acc <= {acc[3:0], acc[7:4]}; // SWAP A
            8'hC5: begin acc <= rd_direct(b1); wr_direct(b1, acc); end // XCH A, direct
            8'hD4: begin acc <= da_res; psw[7] <= da_cy; end // DA A
            8'hD5: begin // DJNZ direct, rel
              wr_direct(b1, rd_direct(b1) - 8'd1);
              if (rd_direct(b1) != 8'd1) pc <= pc + {{8{b2[7]}}, b2};
            end
            8'hE0: acc <= xram_rdata_i; // MOVX A, @DPTR
            8'hF0: ; // MOVX @DPTR, A (strobe via wr_n_o)
            8'hE4: acc <= 8'h00; // CLR A
            8'hE5: acc <= rd_direct(b1); // MOV A, direct
            8'hF4: acc <= ~acc; // CPL A
            8'hF5: wr_direct(b1, acc); // MOV direct, A
            default: begin
              if (b0 >= 8'h08 && b0 <= 8'h0F)      iram[rn_addr(b0[2:0])] <= iram[rn_addr(b0[2:0])] + 8'd1; // INC Rn
              else if (b0 >= 8'h18 && b0 <= 8'h1F) iram[rn_addr(b0[2:0])] <= iram[rn_addr(b0[2:0])] - 8'd1; // DEC Rn
              else if (b0 >= 8'h48 && b0 <= 8'h4F) acc <= acc | iram[rn_addr(b0[2:0])]; // ORL A, Rn
              else if (b0 >= 8'h58 && b0 <= 8'h5F) acc <= acc & iram[rn_addr(b0[2:0])]; // ANL A, Rn
              else if (b0 >= 8'h68 && b0 <= 8'h6F) acc <= acc ^ iram[rn_addr(b0[2:0])]; // XRL A, Rn
              else if (b0 >= 8'h78 && b0 <= 8'h7F) iram[rn_addr(b0[2:0])] <= b1; // MOV Rn, #imm
              else if (b0 >= 8'h88 && b0 <= 8'h8F) wr_direct(b1, iram[rn_addr(b0[2:0])]); // MOV direct, Rn
              else if (b0 >= 8'hA8 && b0 <= 8'hAF) iram[rn_addr(b0[2:0])] <= rd_direct(b1); // MOV Rn, direct
              else if (b0 >= 8'hC8 && b0 <= 8'hCF) begin acc <= iram[rn_addr(b0[2:0])]; iram[rn_addr(b0[2:0])] <= acc; end // XCH A, Rn
              else if (b0 >= 8'hD8 && b0 <= 8'hDF) begin // DJNZ Rn, rel
                iram[rn_addr(b0[2:0])] <= iram[rn_addr(b0[2:0])] - 8'd1;
                if (iram[rn_addr(b0[2:0])] != 8'd1) pc <= pc + {{8{b1[7]}}, b1};
              end else if (b0 >= 8'hE8 && b0 <= 8'hEF) acc <= iram[rn_addr(b0[2:0])]; // MOV A, Rn
              else if (b0 >= 8'hF8) iram[rn_addr(b0[2:0])] <= acc; // MOV Rn, A
              else if ((b0 & 8'h1F) == 8'h01) pc <= {pc[15:11], b0[7:5], b1}; // AJMP
              else if ((b0 & 8'h1F) == 8'h11) begin // ACALL
                iram[RAM_AW'(sp + 8'd1)] <= pc[7:0];
                iram[RAM_AW'(sp + 8'd2)] <= pc[15:8];
                sp <= sp + 8'd2;
                pc <= {pc[15:11], b0[7:5], b1};
              end
            end
          endcase
        end
      endcase
    end
  end

`ifdef FORMAL
  `include "intel_8051_props.sv"
`endif
endmodule
