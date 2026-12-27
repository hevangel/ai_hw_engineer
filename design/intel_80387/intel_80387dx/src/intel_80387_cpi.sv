// 80387 CPU interface: the 386 side of the coprocessor protocol
// (Intel386 DX datasheet 231630 section 5.6, 80387 datasheet 231920
// "bus operation"). The 386 addresses the 80387 with I/O cycles at
// 800000F8h-800000FFh (A31 = 1 drives NPS2#, M/IO# = 0 drives NPS1#; on the
// 386 SX, A23 = 1 at 8000F8h); A2 drives CMD0#:
//   write, CMD0# = 0 (800000F8h): instruction (opcode word)
//   read,  CMD0# = 0 (800000F8h): status word
//   write/read, CMD0# = 1 (800000FCh): operand data, one doubleword per cycle
// The 80387 asserts PEREQ while it wants an operand doubleword (load forms,
// after the opcode) or has one ready (store forms, after execution), BUSY#
// while an instruction executes, and ERROR# while an unmasked exception is
// pending (status ES = 1).
//
// This module wraps the shared x87 controller (design/intel_8087,
// VARIANT 2), which performs the instruction on an operand image here: load
// operands are collected before it starts and stores are buffered and read
// out after it finishes. The bus side is transaction level: wr_i/rd_i
// strobe one completed I/O cycle (the bench's board logic answers READY#).
// A store that an unmasked exception blocks writes nothing (387PRM section
// 3.2.5): BUSY# goes inactive without a PEREQ, and the CPU leaves memory alone.
//
// ASSUMPTION: P1. The opcode word is {5'b11011, opcode[2:0], modrm} in
// D10-D0 (the escape prefix bits are not needed), D16 = 32-bit operand size
// and D17 = protected mode; the 386-to-387 encoding of the operand size and
// mode is not given in the datasheets.
// ASSUMPTION: P2. The 386 keeps the instruction and data pointers and the
// last opcode (80386 errata on FSTENV opcodes; os2museum, "Minor 387
// Documentation Mystery"); the 387 image fields for them are replaced by
// the CPU when stored, so the controller's own pointer registers are unused.
// ASSUMPTION: P3. STEN, READYO# and the 387's own bus-state timing are not
// modelled.
module intel_80387_cpi (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        wr_i,
    input  logic        rd_i,
    input  logic        cmd_i,      // CMD0# low: instruction/status port
    input  logic [31:0] wdata_i,
    output logic [31:0] rdata_o,    // data port (CMD0# high) read value
    output logic [15:0] status_o,   // status port (CMD0# low) read value
    output logic        pereq_o,
    output logic        busy_n_o,
    output logic        error_n_o,
    // State for observation
    output logic [15:0] cw_o, sw_o, tw_o,
    output logic [639:0] regs_o
);
  typedef enum logic [1:0] {P_IDLE, P_LOAD, P_RUN, P_STORE} pstate_t;
  pstate_t st;
  logic [7:0] opcode, modrm;
  logic o32, pm, started;
  logic stored;                    // the instruction wrote its operand image
  logic [6:0] len, cnt;
  logic [7:0] buf_q [108];

  logic cmd_valid, cmd_ready, mem_valid, mem_write, done;
  logic [31:0] mem_addr;
  logic [7:0] mem_wdata;
  /* verilator lint_off UNUSEDSIGNAL */
  logic ax_write, busy_unused, int_unused, unsupported_unused;
  logic [15:0] ax_unused;
  logic [24:0] mem_addr_hi = mem_addr[31:7];
  /* verilator lint_on UNUSEDSIGNAL */

  assign cmd_valid = st == P_RUN && !started;
  intel_8087 #(.VARIANT(2), .AW(32)) u_fpu (
      .clk(clk), .rst_n(rst_n), .cmd_valid_i(cmd_valid), .cmd_ready_o(cmd_ready),
      .opcode_i(opcode), .modrm_i(modrm), .address_i(32'd0), .instruction_i(32'd0),
      .cpu_wait_i(1'b0), .cs_sel_i(16'd0), .ds_sel_i(16'd0), .protected_i(pm),
      .opsize32_i(o32), .ax_write_o(ax_write), .ax_o(ax_unused), .mem_valid_o(mem_valid),
      .mem_write_o(mem_write), .mem_address_o(mem_addr), .mem_wdata_o(mem_wdata),
      .mem_ready_i(1'b1), .mem_rdata_i(buf_q[mem_addr[6:0]]), .busy_o(busy_unused),
      .int_o(int_unused), .done_o(done), .unsupported_o(unsupported_unused),
      .control_o(cw_o), .status_o(sw_o), .tags_o(tw_o), .registers_o(regs_o));

  assign busy_n_o = st == P_IDLE;
  assign error_n_o = !sw_o[7];
  assign pereq_o = (st == P_LOAD) || (st == P_STORE);
  assign status_o = sw_o;
  assign rdata_o = {buf_q[7'(cnt + 7'd3)], buf_q[7'(cnt + 7'd2)], buf_q[7'(cnt + 7'd1)], buf_q[cnt]};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st <= P_IDLE; opcode <= 8'b0; modrm <= 8'b0; o32 <= 1'b0; pm <= 1'b0; stored <= 1'b0;
      started <= 1'b0; len <= 7'd0; cnt <= 7'd0;
    end else begin
      if (mem_valid && mem_write) buf_q[mem_addr[6:0]] <= mem_wdata;
      case (st)
        P_IDLE: if (wr_i && cmd_i) begin
          opcode <= {5'b11011, wdata_i[10:8]};
          modrm <= wdata_i[7:0];
          o32 <= wdata_i[16];
          pm <= wdata_i[17];
          len <= esc_len(wdata_i[10:8], wdata_i[7:0], wdata_i[16]);
          stored <= 1'b0;
          cnt <= 7'd0;
          started <= 1'b0;
          st <= (esc_len(wdata_i[10:8], wdata_i[7:0], wdata_i[16]) != 7'd0 &&
                 !esc_store(wdata_i[10:8], wdata_i[7:0])) ? P_LOAD : P_RUN;
        end
        P_LOAD: if (wr_i && !cmd_i) begin
          for (int k = 0; k < 4; k++) if (7'(cnt + 7'(k)) < 7'd108) buf_q[7'(cnt + 7'(k))] <= wdata_i[8 * k +: 8];
          cnt <= cnt + 7'd4;
          if (cnt + 7'd4 >= len) st <= P_RUN;
        end
        P_RUN: begin
          if (cmd_valid && cmd_ready) started <= 1'b1;
          if (mem_valid && mem_write) stored <= 1'b1;
          if (started && done) begin
            cnt <= 7'd0;
            st <= stored ? P_STORE : P_IDLE;
          end
        end
        default: if (rd_i && !cmd_i) begin
          cnt <= cnt + 7'd4;
          if (cnt + 7'd4 >= len) st <= P_IDLE;
        end
      endcase
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [6:0] esc_len(input logic [2:0] op, input logic [7:0] md,
                                         input logic wide);
    logic [6:0] n;
    n = 7'd0;
    if (md[7:6] != 2'b11) case (op)
      3'd0: n = 7'd4;
      3'd4: n = 7'd8;
      3'd2: n = 7'd4;
      3'd6: n = 7'd2;
      3'd1: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd4;
        3'd4, 3'd6: n = wide ? 7'd28 : 7'd14;
        3'd5, 3'd7: n = 7'd2;
        default: n = 7'd0;
      endcase
      3'd5: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd8;
        3'd4, 3'd6: n = wide ? 7'd108 : 7'd94;
        3'd7: n = 7'd2;
        default: n = 7'd0;
      endcase
      3'd3: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd4;
        3'd5, 3'd7: n = 7'd10;
        default: n = 7'd0;
      endcase
      default: case (md[5:3])     // DF
        3'd0, 3'd2, 3'd3: n = 7'd2;
        3'd4, 3'd6: n = 7'd10;
        3'd5, 3'd7: n = 7'd8;
        default: n = 7'd0;
      endcase
    endcase
    esc_len = n;
  endfunction

  // ESC forms that write memory (stores, FSTENV, FSAVE, FSTCW, FSTSW).
  function automatic logic esc_store(input logic [2:0] op, input logic [7:0] md);
    logic w;
    w = 1'b0;
    if (md[7:6] != 2'b11) case (op)
      3'd1: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      3'd5, 3'd3: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      3'd7: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      default: w = 1'b0;
    endcase
    esc_store = w;
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
