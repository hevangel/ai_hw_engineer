`timescale 1ns/1ps
// Intel 8085 Core Execution Engine (transactional bus interface).
// Implements the full documented 8080 ISA plus 8085 additions:
//   - RIM (20h), SIM (30h), SID/SOD serial I/O
//   - TRAP (NMI, edge+level, 0024h)
//   - RST 7.5 (edge-latched, 003Ch), RST 6.5 (level, 0034h), RST 5.5 (level, 002Ch)
//   - INTR (level, external vector)
// Fixed priority: TRAP > RST 7.5 > RST 6.5 > RST 5.5 > INTR.
module intel_8085 (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clk_en,
    input  logic        bus_ready_i,
    input  logic [7:0]  bus_rdata_i,
    input  logic        trap_i,
    input  logic        rst75_i,
    input  logic        rst65_i,
    input  logic        rst55_i,
    input  logic        intr_i,
    input  logic        hold_i,
    input  logic        sid_i,
    output logic        sod_o,
    output logic        bus_req_o,
    output logic        bus_write_o,
    output logic        bus_io_o,
    output logic        bus_intack_o,
    output logic        bus_fetch_o,
    output logic [15:0] bus_addr_o,
    output logic [7:0]  bus_wdata_o,
    output logic        inte_o,
    output logic        hlda_o,
    output logic        halted_o,
    output logic        retire_o,
    output logic        fault_o,
    output logic [15:0] pc_o,
    output logic [15:0] sp_o,
    output logic [55:0] regs_o,
    output logic [7:0]  flags_o,
    output logic [2:0]  mask_o,
    output logic [2:0]  pend_o
);
  typedef enum logic [4:0] {
    BOUNDARY, FETCH, DECODE, OP_LO, OP_HI,
    MEM_RD, MEM_WR, POP_LO, POP_HI, PUSH_HI, PUSH_LO,
    X_RLO, X_RHI, X_WHI, X_WLO, IO_RD, IO_WR, IRQ_FETCH, FAULT
  } state_t;

  state_t state;
  logic [7:0]  a, b, c, d, e, h, l, flags, op, operand_lo, saved_lo, write_data;
  logic [15:0] pc, sp, effective_address, push_value, jump_target, exchange_value;
  logic        injected, push_jump, pop_return, ei_delay;

  // 8085 interrupt masks, latches, and serial output
  logic       mask_75, mask_65, mask_55;
  logic       trap_latch, trap_prev;
  logic       rst75_latch, rst75_prev;
  logic       sod_q;

  logic [3:0]  alu_kind;
  logic [7:0]  alu_lhs, alu_rhs, alu_value, alu_flags;
  logic [16:0] pair_sum;
  logic [15:0] immediate_word;
  logic        unused_reserved;
  assign unused_reserved = flags[5] ^ flags[3] ^ flags[1];

  // Interrupt eligibility
  logic req_trap, req_75, req_65, req_55, req_intr;
  assign req_trap = trap_latch;
  assign req_75   = inte_o && !ei_delay && !mask_75 && rst75_latch;
  assign req_65   = inte_o && !ei_delay && !mask_65 && rst65_i;
  assign req_55   = inte_o && !ei_delay && !mask_55 && rst55_i;
  assign req_intr = inte_o && !ei_delay && intr_i;

  assign pc_o    = pc;
  assign sp_o    = sp;
  assign regs_o  = {a, b, c, d, e, h, l};
  assign flags_o = {flags[7:6], 1'b0, flags[4], 1'b0, flags[2], 1'b1, flags[0]};
  assign sod_o   = sod_q;
  assign mask_o  = {mask_75, mask_65, mask_55};
  assign pend_o  = {rst75_latch, rst65_i, rst55_i};

  assign immediate_word = {bus_rdata_i, operand_lo};
  assign pair_sum = {1'b0, h, l} + {1'b0, get_pair(op[5:4])};

  intel_8085_alu alu (
      .kind_i  (alu_kind),
      .lhs_i   (alu_lhs),
      .rhs_i   (alu_rhs),
      .flags_i (flags_o),
      .value_o (alu_value),
      .flags_o (alu_flags)
  );

  function automatic logic [7:0] get_reg(input logic [2:0] index);
    case (index)
      3'd0: get_reg = b; 3'd1: get_reg = c; 3'd2: get_reg = d; 3'd3: get_reg = e;
      3'd4: get_reg = h; 3'd5: get_reg = l; 3'd7: get_reg = a; default: get_reg = 8'd0;
    endcase
  endfunction

  task automatic set_reg(input logic [2:0] index, input logic [7:0] value);
    case (index)
      3'd0: b <= value; 3'd1: c <= value; 3'd2: d <= value; 3'd3: e <= value;
      3'd4: h <= value; 3'd5: l <= value; 3'd7: a <= value; default: ;
    endcase
  endtask

  function automatic logic [15:0] get_pair(input logic [1:0] index);
    case (index)
      2'd0: get_pair = {b, c}; 2'd1: get_pair = {d, e};
      2'd2: get_pair = {h, l}; default: get_pair = sp;
    endcase
  endfunction

  task automatic set_pair(input logic [1:0] index, input logic [15:0] value);
    case (index)
      2'd0: begin b <= value[15:8]; c <= value[7:0]; end
      2'd1: begin d <= value[15:8]; e <= value[7:0]; end
      2'd2: begin h <= value[15:8]; l <= value[7:0]; end
      2'd3: sp <= value;
    endcase
  endtask

  function automatic logic condition(input logic [2:0] index);
    case (index)
      3'd0: condition = !flags[6]; 3'd1: condition = flags[6];
      3'd2: condition = !flags[0]; 3'd3: condition = flags[0];
      3'd4: condition = !flags[2]; 3'd5: condition = flags[2];
      3'd6: condition = !flags[7]; 3'd7: condition = flags[7];
    endcase
  endfunction

  function automatic logic word_operand(input logic [7:0] instruction);
    word_operand = ((instruction & 8'hCF) == 8'h01) ||
        instruction == 8'h22 || instruction == 8'h2A ||
        instruction == 8'h32 || instruction == 8'h3A ||
        (instruction & 8'hC7) == 8'hC2 || (instruction & 8'hC7) == 8'hC4 ||
        instruction == 8'hC3 || instruction == 8'hCD;
  endfunction

  // Keep 20h (RIM) and 30h (SIM) distinct; map documented 8080 aliases cleanly.
  function automatic logic [7:0] canonical_opcode(input logic [7:0] instruction);
    case (instruction)
      8'h08, 8'h10, 8'h18, 8'h28, 8'h38: canonical_opcode = 8'h00;
      8'hCB: canonical_opcode = 8'hC3;
      8'hD9: canonical_opcode = 8'hC9;
      8'hDD, 8'hED, 8'hFD: canonical_opcode = 8'hCD;
      default: canonical_opcode = instruction;
    endcase
  endfunction

  task automatic finish_instruction;
    retire_o <= 1'b1;
    state <= BOUNDARY;
    if (ei_delay) ei_delay <= 1'b0;
  endtask

  always_comb begin
    alu_kind = {1'b0, op[5:3]};
    alu_lhs = a;
    alu_rhs = get_reg(op[2:0]);
    if (state == MEM_RD || state == OP_LO) alu_rhs = bus_rdata_i;
    if ((op & 8'hC7) == 8'h04 || (op & 8'hC7) == 8'h05) begin
      alu_kind = op[0] ? 4'd9 : 4'd8;
      alu_lhs = (state == MEM_RD) ? bus_rdata_i : get_reg(op[5:3]);
    end
    case (op)
      8'h27: alu_kind = 4'd10;
      8'h07: alu_kind = 4'd11;
      8'h0F: alu_kind = 4'd12;
      8'h17: alu_kind = 4'd13;
      8'h1F: alu_kind = 4'd14;
      8'h2F: alu_kind = 4'd15;
      default: ;
    endcase
  end

  always_comb begin
    bus_req_o    = 1'b1;
    bus_write_o  = 1'b0;
    bus_io_o     = 1'b0;
    bus_intack_o = 1'b0;
    bus_fetch_o  = 1'b0;
    bus_addr_o   = pc;
    bus_wdata_o  = 8'd0;
    case (state)
      FETCH:     bus_fetch_o = 1'b1;
      IRQ_FETCH: begin bus_intack_o = 1'b1; bus_fetch_o = 1'b1; end
      OP_LO, OP_HI: if (injected) bus_intack_o = 1'b1;
      MEM_RD:    bus_addr_o = effective_address;
      MEM_WR: begin
        bus_addr_o  = effective_address;
        bus_write_o = 1'b1;
        bus_wdata_o = write_data;
      end
      POP_LO, POP_HI, X_RLO: bus_addr_o = sp;
      X_RHI: bus_addr_o = sp + 16'd1;
      PUSH_HI, PUSH_LO: begin
        bus_addr_o  = sp;
        bus_write_o = 1'b1;
        bus_wdata_o = (state == PUSH_HI) ? push_value[15:8] : push_value[7:0];
      end
      X_WHI, X_WLO: begin
        bus_addr_o  = (state == X_WLO) ? sp : (sp + 16'd1);
        bus_write_o = 1'b1;
        bus_wdata_o = (state == X_WLO) ? push_value[7:0] : push_value[15:8];
      end
      IO_RD, IO_WR: begin
        bus_addr_o  = {operand_lo, operand_lo};
        bus_io_o    = 1'b1;
        bus_write_o = (state == IO_WR);
        bus_wdata_o = a;
      end
      default: bus_req_o = 1'b0;
    endcase
    if (hlda_o || !rst_n || fault_o) bus_req_o = 1'b0;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      retire_o    <= 1'b0;
      state       <= BOUNDARY;
      pc          <= 16'h0000;
      op          <= 8'h00;
      injected    <= 1'b0;
      inte_o      <= 1'b0;
      hlda_o      <= 1'b0;
      halted_o    <= 1'b0;
      fault_o     <= 1'b0;
      ei_delay    <= 1'b0;
      mask_75     <= 1'b1;
      mask_65     <= 1'b1;
      mask_55     <= 1'b1;
      trap_latch  <= 1'b0;
      trap_prev   <= 1'b0;
      rst75_latch <= 1'b0;
      rst75_prev  <= 1'b0;
      sod_q       <= 1'b0;
    end else if (clk_en) begin
      retire_o <= 1'b0;
      // Edge detectors for TRAP and RST 7.5 run continuously regardless of state/mask.
      trap_prev  <= trap_i;
      rst75_prev <= rst75_i;
      if (trap_i && !trap_prev)   trap_latch  <= 1'b1;
      if (rst75_i && !rst75_prev) rst75_latch <= 1'b1;

      if (hlda_o) begin
        if (!hold_i) hlda_o <= 1'b0;
      end else if (bus_req_o && !bus_ready_i) begin
        // Wait preserves every transaction field and architectural register.
      end else begin
        if (bus_req_o && hold_i) hlda_o <= 1'b1;
        case (state)
          BOUNDARY: begin
            if (hold_i) begin
              hlda_o <= 1'b1;
            end else if (req_trap) begin
              trap_latch  <= 1'b0;
              inte_o      <= 1'b0;
              ei_delay    <= 1'b0;
              halted_o    <= 1'b0;
              injected    <= 1'b0;
              push_value  <= pc;
              jump_target <= 16'h0024;
              push_jump   <= 1'b1;
              sp          <= sp - 16'd1;
              state       <= PUSH_HI;
            end else if (req_75) begin
              rst75_latch <= 1'b0;
              inte_o      <= 1'b0;
              halted_o    <= 1'b0;
              injected    <= 1'b0;
              push_value  <= pc;
              jump_target <= 16'h003C;
              push_jump   <= 1'b1;
              sp          <= sp - 16'd1;
              state       <= PUSH_HI;
            end else if (req_65) begin
              inte_o      <= 1'b0;
              halted_o    <= 1'b0;
              injected    <= 1'b0;
              push_value  <= pc;
              jump_target <= 16'h0034;
              push_jump   <= 1'b1;
              sp          <= sp - 16'd1;
              state       <= PUSH_HI;
            end else if (req_55) begin
              inte_o      <= 1'b0;
              halted_o    <= 1'b0;
              injected    <= 1'b0;
              push_value  <= pc;
              jump_target <= 16'h002C;
              push_jump   <= 1'b1;
              sp          <= sp - 16'd1;
              state       <= PUSH_HI;
            end else if (req_intr) begin
              inte_o   <= 1'b0;
              halted_o <= 1'b0;
              injected <= 1'b1;
              state    <= IRQ_FETCH;
            end else if (!halted_o) begin
              state    <= FETCH;
              injected <= 1'b0;
            end
          end
          FETCH: begin
            op    <= canonical_opcode(bus_rdata_i);
            pc    <= pc + 16'd1;
            state <= DECODE;
          end
          IRQ_FETCH: begin
            op    <= canonical_opcode(bus_rdata_i);
            state <= DECODE;
          end
          DECODE: begin
            if (word_operand(op) || (op & 8'hC7) == 8'h06 || (op & 8'hC7) == 8'hC6 ||
                op == 8'hD3 || op == 8'hDB) begin
              state <= OP_LO;
            end else if (op[7:6] == 2'b01) begin
              if (op == 8'h76) begin
                halted_o <= 1'b1;
                finish_instruction();
              end else if (op[2:0] == 3'd6) begin
                effective_address <= {h, l};
                state <= MEM_RD;
              end else if (op[5:3] == 3'd6) begin
                effective_address <= {h, l};
                write_data <= get_reg(op[2:0]);
                state <= MEM_WR;
              end else begin
                set_reg(op[5:3], get_reg(op[2:0]));
                finish_instruction();
              end
            end else if (op[7:6] == 2'b10) begin
              if (op[2:0] == 3'd6) begin
                effective_address <= {h, l};
                state <= MEM_RD;
              end else begin
                a <= alu_value;
                flags <= alu_flags;
                finish_instruction();
              end
            end else if ((op & 8'hC7) == 8'h04 || (op & 8'hC7) == 8'h05) begin
              if (op[5:3] == 3'd6) begin
                effective_address <= {h, l};
                state <= MEM_RD;
              end else begin
                set_reg(op[5:3], alu_value);
                flags <= alu_flags;
                finish_instruction();
              end
            end else if ((op & 8'hCF) == 8'h03 || (op & 8'hCF) == 8'h0B) begin
              set_pair(op[5:4], op[3] ? (get_pair(op[5:4]) - 16'd1) : (get_pair(op[5:4]) + 16'd1));
              finish_instruction();
            end else if ((op & 8'hCF) == 8'h09) begin
              h <= pair_sum[15:8];
              l <= pair_sum[7:0];
              flags[0] <= pair_sum[16];
              finish_instruction();
            end else if (op == 8'h0A || op == 8'h1A || op == 8'h02 || op == 8'h12) begin
              effective_address <= op[4] ? {d, e} : {b, c};
              write_data <= a;
              state <= op[3] ? MEM_RD : MEM_WR;
            end else if (op == 8'hC9 || (op & 8'hC7) == 8'hC0) begin
              if (op == 8'hC9 || condition(op[5:3])) begin
                pop_return <= 1'b1;
                state <= POP_LO;
              end else finish_instruction();
            end else if ((op & 8'hCF) == 8'hC1) begin
              pop_return <= 1'b0;
              state <= POP_LO;
            end else if ((op & 8'hCF) == 8'hC5) begin
              push_value <= (op[5:4] == 2'd3) ? {a, flags_o} : get_pair(op[5:4]);
              push_jump <= 1'b0;
              sp <= sp - 16'd1;
              state <= PUSH_HI;
            end else if ((op & 8'hC7) == 8'hC7) begin
              push_value <= pc;
              jump_target <= {10'd0, op[5:3], 3'd0};
              push_jump <= 1'b1;
              sp <= sp - 16'd1;
              state <= PUSH_HI;
            end else case (op)
              8'h00: finish_instruction();
              8'h20: begin // RIM: {SID, I7.5, I6.5, I5.5, INTE, M7.5, M6.5, M5.5}
                a <= {sid_i, rst75_latch, rst65_i, rst55_i, inte_o, mask_75, mask_65, mask_55};
                finish_instruction();
              end
              8'h30: begin // SIM: SOD, R7.5, MSE -> M7.5..M5.5
                if (a[6]) sod_q <= a[7];
                if (a[4]) rst75_latch <= 1'b0;
                if (a[3]) begin
                  mask_75 <= a[2];
                  mask_65 <= a[1];
                  mask_55 <= a[0];
                end
                finish_instruction();
              end
              8'h07, 8'h0F, 8'h17, 8'h1F, 8'h27, 8'h2F: begin
                a <= alu_value;
                flags <= alu_flags;
                finish_instruction();
              end
              8'h37: begin flags[0] <= 1'b1; finish_instruction(); end
              8'h3F: begin flags[0] <= !flags[0]; finish_instruction(); end
              8'hE9: begin pc <= {h, l}; finish_instruction(); end
              8'hF9: begin sp <= {h, l}; finish_instruction(); end
              8'hEB: begin h <= d; l <= e; d <= h; e <= l; finish_instruction(); end
              8'hE3: begin push_value <= {h, l}; state <= X_RLO; end
              8'hF3: begin inte_o <= 1'b0; ei_delay <= 1'b0; finish_instruction(); end
              8'hFB: begin
                retire_o <= 1'b1;
                state    <= BOUNDARY;
                inte_o   <= 1'b1;
                ei_delay <= 1'b1;
              end
              default: begin fault_o <= 1'b1; state <= FAULT; end
            endcase
          end
          OP_LO: begin
            operand_lo <= bus_rdata_i;
            if (!injected) pc <= pc + 16'd1;
            if (word_operand(op)) state <= OP_HI;
            else if ((op & 8'hC7) == 8'h06) begin
              if (op[5:3] == 3'd6) begin
                effective_address <= {h, l};
                write_data <= bus_rdata_i;
                state <= MEM_WR;
              end else begin
                set_reg(op[5:3], bus_rdata_i);
                finish_instruction();
              end
            end else if ((op & 8'hC7) == 8'hC6) begin
              a <= alu_value;
              flags <= alu_flags;
              finish_instruction();
            end else state <= (op == 8'hD3) ? IO_WR : IO_RD;
          end
          OP_HI: begin
            if (!injected) pc <= pc + 16'd1;
            if ((op & 8'hCF) == 8'h01) begin
              set_pair(op[5:4], immediate_word);
              finish_instruction();
            end else if (op == 8'hC3 || (op & 8'hC7) == 8'hC2) begin
              if (op == 8'hC3 || condition(op[5:3])) pc <= immediate_word;
              finish_instruction();
            end else if (op == 8'hCD || (op & 8'hC7) == 8'hC4) begin
              if (op == 8'hCD || condition(op[5:3])) begin
                push_value  <= injected ? pc : (pc + 16'd1);
                jump_target <= immediate_word;
                push_jump   <= 1'b1;
                sp          <= sp - 16'd1;
                state       <= PUSH_HI;
              end else finish_instruction();
            end else begin
              effective_address <= immediate_word;
              write_data <= (op == 8'h22) ? l : a;
              state <= op[3] ? MEM_RD : MEM_WR;
            end
          end
          MEM_RD: begin
            if (op == 8'h2A) begin
              l <= bus_rdata_i;
              effective_address <= effective_address + 16'd1;
              op <= 8'h2B;
              state <= MEM_RD;
            end else if (op == 8'h2B) begin
              h <= bus_rdata_i;
              finish_instruction();
            end else if (op[7:6] == 2'b01) begin
              set_reg(op[5:3], bus_rdata_i);
              finish_instruction();
            end else if (op[7:6] == 2'b10) begin
              a <= alu_value;
              flags <= alu_flags;
              finish_instruction();
            end else if ((op & 8'hC7) == 8'h04 || (op & 8'hC7) == 8'h05) begin
              write_data <= alu_value;
              flags <= alu_flags;
              state <= MEM_WR;
            end else begin
              a <= bus_rdata_i;
              finish_instruction();
            end
          end
          MEM_WR: begin
            if (op == 8'h22) begin
              effective_address <= effective_address + 16'd1;
              write_data <= h;
              op <= 8'h23;
            end else finish_instruction();
          end
          POP_LO: begin saved_lo <= bus_rdata_i; sp <= sp + 16'd1; state <= POP_HI; end
          POP_HI: begin
            sp <= sp + 16'd1;
            if (pop_return) pc <= {bus_rdata_i, saved_lo};
            else if (op[5:4] == 2'd3) begin
              a <= bus_rdata_i;
              flags <= {saved_lo[7:6], 1'b0, saved_lo[4], 1'b0, saved_lo[2], 1'b1, saved_lo[0]};
            end else set_pair(op[5:4], {bus_rdata_i, saved_lo});
            finish_instruction();
          end
          PUSH_HI: begin sp <= sp - 16'd1; state <= PUSH_LO; end
          PUSH_LO: begin if (push_jump) pc <= jump_target; finish_instruction(); end
          X_RLO: begin saved_lo <= bus_rdata_i; state <= X_RHI; end
          X_RHI: begin exchange_value <= {bus_rdata_i, saved_lo}; state <= X_WHI; end
          X_WHI: state <= X_WLO;
          X_WLO: begin h <= exchange_value[15:8]; l <= exchange_value[7:0]; finish_instruction(); end
          IO_RD: begin a <= bus_rdata_i; finish_instruction(); end
          IO_WR: finish_instruction();
          default: ;
        endcase
      end
    end
  end

`ifdef FORMAL
  `include "intel_8085_props.sv"
`endif
endmodule
