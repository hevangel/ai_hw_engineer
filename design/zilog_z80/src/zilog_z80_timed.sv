// Zilog Z80 with instruction-level T-state timing.
//
// Wraps the functional core for boards that need NMOS Z80 instruction totals
// without pin-level cycles. t_i marks one T-state. Each bus transfer takes
// its documented length (M1 fetch and I/O 4, memory 3, interrupt
// acknowledge 6); internal core steps run between T-states and are free; the
// internal T-states of the documented instruction time are then spent after
// the instruction retires. Totals per instruction and for NMI and IM 0 (RST),
// IM 1 and IM 2 entry are exact (tb/timing_harness.cpp); the position of the
// internal states inside an instruction is not.
module zilog_z80_timed (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        t_i,          // one T-state per clock edge when high

    output logic        bus_req_o,
    output logic        xfer_o,       // one clock: the transfer completes now
    output logic        bus_write_o,
    output logic [15:0] bus_addr_o,
    output logic [7:0]  bus_wdata_o,
    input  logic [7:0]  bus_rdata_i,
    output logic        bus_io_o,
    output logic        bus_intack_o,
    output logic        bus_m1_o,

    input  logic        int_i,
    input  logic        nmi_i,

    output logic        retire_o,
    output logic        fault_o,
    output logic        halt_o,
    output logic [15:0] pc_o
);
  logic        ready, core_ce, core_iff1;
  logic [1:0]  core_im;
  logic [63:0] regs;
  logic [2:0]  tcount, tlast;
  logic [3:0]  stall;

  // Instruction being executed, collected from its opcode fetches.
  logic        have_op, pfx_cb, pfx_ed, pfx_idx;
  logic [7:0]  op;
  logic [15:0] start_pc;
  logic        started;
  // Interrupt entry in progress. NMI starts with an opcode fetch that does not
  // advance PC; INT starts with an acknowledge cycle.
  logic        m1_seen, irq_seq, irq_second;
  logic [15:0] m1_addr;

  always_comb begin
    if (bus_intack_o)               tlast = 3'd5;
    else if (bus_m1_o || bus_io_o)  tlast = 3'd3;
    else                            tlast = 3'd2;
  end

  // ------------------------------------------------- internal T-state table
  wire [1:0] x = op[7:6];
  wire [2:0] y = op[5:3];
  wire [2:0] z = op[2:0];
  wire       flag_z = regs[54], flag_c = regs[48];
  wire       flag_p = regs[50], flag_s = regs[55];
  logic      cond;
  always_comb begin
    case (y)
      3'd0: cond = !flag_z;
      3'd1: cond = flag_z;
      3'd2: cond = !flag_c;
      3'd3: cond = flag_c;
      3'd4: cond = !flag_p;
      3'd5: cond = flag_p;
      3'd6: cond = !flag_s;
      default: cond = flag_s;
    endcase
  end
  wire jr_cond = (y[1:0] == 2'd0) ? !flag_z : (y[1:0] == 2'd1) ? flag_z
               : (y[1:0] == 2'd2) ? !flag_c : flag_c;

  logic [3:0] extra;
  always_comb begin
    extra = 4'd0;
    if (pfx_cb) begin
      // DD CB d op: three states beyond the bytes moved; CB r: none.
      if (pfx_idx)          extra = 4'd3;
      else if (z == 3'd6)   extra = 4'd1;
    end else if (pfx_ed) begin
      if (x == 2'd1 && z == 3'd2)                 extra = 4'd7;  // ADC/SBC HL
      else if (x == 2'd1 && z == 3'd7 && !y[2])   extra = 4'd1;  // LD I/R,A
      else if (x == 2'd1 && z == 3'd7 && !y[1])   extra = 4'd4;  // RRD/RLD
      else if (x == 2'd2 && y[2] && z <= 3'd3) begin            // block ops
        if (z == 3'd0)      extra = 4'd2;
        else if (z == 3'd1) extra = 4'd5;
        else                extra = 4'd1;
        if (y[1] && pc_o == start_pc) extra = extra + 4'd5;     // repeats
      end
    end else begin
      case (x)
        2'd0: case (z)
          3'd0: if (y == 3'd2)      extra = (regs[47:40] != 8'd0) ? 4'd6 : 4'd1;
                else if (y == 3'd3) extra = 4'd5;
                else if (y[2])      extra = jr_cond ? 4'd5 : 4'd0;
          3'd1: if (y[0]) extra = 4'd7;                          // ADD HL,rr
          3'd3: extra = 4'd2;                                    // INC/DEC rr
          3'd4, 3'd5: if (y == 3'd6) extra = pfx_idx ? 4'd6 : 4'd1;
          3'd6: if (y == 3'd6 && pfx_idx) extra = 4'd2;          // LD (IX+d),n
          default: ;
        endcase
        2'd1: if (pfx_idx && (y == 3'd6) != (z == 3'd6)) extra = 4'd5;
        2'd2: if (pfx_idx && z == 3'd6) extra = 4'd5;
        default: case (z)
          3'd0: extra = 4'd1;                                    // RET cc
          3'd1: if (y == 3'd7) extra = 4'd2;                     // LD SP,HL
          3'd3: if (y == 3'd4) extra = 4'd3;                     // EX (SP),HL
          3'd4: if (cond) extra = 4'd1;                          // CALL cc
          3'd5: extra = 4'd1;                                    // PUSH, CALL
          3'd7: extra = 4'd1;                                    // RST
          default: ;
        endcase
      endcase
    end
  end

  // ------------------------------------------------------------- sequencing
  wire nmi_entry = m1_seen && pc_o == m1_addr && !halt_o;
  wire int_entry = xfer_o && bus_intack_o;
  wire retiring = retire_o && !irq_seq;
  wire blocked  = (stall != 4'd0) || (retiring && extra != 4'd0);

  assign ready   = bus_req_o && (tcount >= tlast);
  assign core_ce = !blocked && (!bus_req_o || t_i);
  assign xfer_o  = core_ce && ready;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tcount <= 3'd0; stall <= 4'd0;
      have_op <= 1'b0; pfx_cb <= 1'b0; pfx_ed <= 1'b0; pfx_idx <= 1'b0;
      op <= 8'd0; start_pc <= 16'd0; started <= 1'b0;
      m1_seen <= 1'b0; irq_seq <= 1'b0; irq_second <= 1'b0; m1_addr <= 16'd0;
    end else begin
      if (bus_req_o && t_i && !blocked)
        tcount <= ready ? 3'd0 : tcount + 3'd1;

      if (stall != 4'd0) begin
        if (t_i) stall <= stall - 4'd1;
      end else if (retiring && extra != 4'd0) begin
        stall <= t_i ? extra - 4'd1 : extra;
      end

      if (retiring) begin
        have_op <= 1'b0; started <= 1'b0;
        pfx_cb <= 1'b0; pfx_ed <= 1'b0; pfx_idx <= 1'b0;
      end

      m1_seen <= 1'b0;
      if (xfer_o) begin
        if (bus_m1_o) begin
          m1_seen <= 1'b1;
          m1_addr <= bus_addr_o;
        end
        if (!started) begin
          started <= 1'b1;
          start_pc <= bus_addr_o;
        end
        if (bus_m1_o && !have_op) begin
          if ((bus_rdata_i == 8'hDD || bus_rdata_i == 8'hFD) && !pfx_cb && !pfx_ed)
            pfx_idx <= 1'b1;
          else if (bus_rdata_i == 8'hED && !pfx_cb && !pfx_ed) begin
            pfx_ed <= 1'b1;
            pfx_idx <= 1'b0;
          end else if (bus_rdata_i == 8'hCB && !pfx_cb && !pfx_ed) pfx_cb <= 1'b1;
          else begin
            op <= bus_rdata_i;
            have_op <= 1'b1;
          end
        end else if (pfx_cb && pfx_idx && !bus_write_o) begin
          // DD CB d op: the operation byte is the second operand fetch.
          if (bus_addr_o == start_pc + 16'd3) op <= bus_rdata_i;
        end

        // Two stack writes end an interrupt entry.
        if (irq_seq && bus_write_o) begin
          irq_second <= 1'b1;
          if (irq_second) begin
            irq_seq <= 1'b0;
            // One state remains in every mode: NMI is 4+3+3 of 11, IM 0 RST
            // and IM 1 are 6+3+3 of 13, IM 2 adds two vector reads for 19.
            stall <= 4'd1;
          end
        end
      end

      // In IM 0 only an RST from the device is an entry sequence; another
      // instruction byte is left to the core and is not timed here.
      if (nmi_entry || (int_entry && (core_im != 2'd0 || bus_rdata_i[7:6] == 2'b11
                                      && bus_rdata_i[2:0] == 3'b111))) begin
        irq_seq <= 1'b1;
        irq_second <= 1'b0;
        have_op <= 1'b0; started <= 1'b0;
        op <= 8'd0;          // the interrupted instruction's states are spent
        pfx_cb <= 1'b0; pfx_ed <= 1'b0; pfx_idx <= 1'b0;
      end
    end
  end

  zilog_z80 u_core (
      .clk(clk), .rst_n(rst_n), .ce_i(core_ce),
      .bus_req_o(bus_req_o), .bus_ready_i(ready), .bus_write_o(bus_write_o),
      .bus_addr_o(bus_addr_o), .bus_wdata_o(bus_wdata_o),
      .bus_rdata_i(bus_rdata_i), .bus_io_o(bus_io_o),
      .bus_intack_o(bus_intack_o), .bus_m1_o(bus_m1_o),
      .int_i(int_i), .nmi_i(nmi_i),
      .retire_o(retire_o), .fault_o(fault_o), .halt_o(halt_o),
      .iff1_o(core_iff1), .im_o(core_im), .pc_o(pc_o), .sp_o(), .ix_o(),
      .iy_o(), .wz_o(), .i_o(), .r_o(), .regs_o(regs), .alt_o()
  );
endmodule
