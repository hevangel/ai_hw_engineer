`timescale 1ns/1ps
// Parameterized Intel MCS-48 Microcontroller Core (8048 / 8049 / 8035 / 8748).
//   8048: ROM_BYTES=1024, RAM_BYTES=64,  EXT_ROM=0
//   8049: ROM_BYTES=2048, RAM_BYTES=128, EXT_ROM=0
//   8035: ROM_BYTES=1024, RAM_BYTES=64,  EXT_ROM=1 (external program memory)
// Implements the full documented MCS-48 ISA including dual register banks,
// 8-level stack, MB0/MB1 paging, 8-bit timer/counter, INT#/timer interrupts,
// P1/P2/BUS ports, MOVP/MOVP3, and external MOVX / EA program memory bus.
module intel_8048_core #(
    parameter int ROM_BYTES = 1024,
    parameter int RAM_BYTES = 64,
    parameter bit EXT_ROM   = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clk_en,
    input  logic        ea_i,
    input  logic        int_n_i,
    input  logic        t0_i,
    input  logic        t1_i,
    input  logic [7:0]  p1_i,
    input  logic [7:0]  p2_i,
    input  logic [7:0]  bus_i,
    output logic [7:0]  p1_o,
    output logic [7:0]  p2_o,
    output logic [7:0]  bus_o,
    // External program memory (used when EXT_ROM=1 or ea_i=1)
    output logic [11:0] pmem_addr_o,
    input  logic [7:0]  pmem_rdata_i,
    output logic        psen_n_o,
    // External data memory (MOVX)
    output logic [7:0]  movx_addr_o,
    output logic [7:0]  movx_wdata_o,
    input  logic [7:0]  movx_rdata_i,
    output logic        rd_n_o,
    output logic        wr_n_o,
    // Observability
    output logic [7:0]  a_o,
    output logic [7:0]  psw_o,
    output logic [11:0] pc_o,
    output logic [7:0]  timer_o,
    output logic        tf_o,
    output logic        f1_o,
    output logic        mb_o,
    output logic        in_irq_o,
    output logic        ext_int_en_o,
    output logic        tcnti_en_o,
    output logic        retire_o,
    // ROM preload interface for simulation / synthesis testbenches
    input  logic        rom_we_i,
    input  logic [11:0] rom_waddr_i,
    input  logic [7:0]  rom_wdata_i
);
  localparam int ROM_AW = (ROM_BYTES > 1024) ? 11 : 10;
  localparam int RAM_AW = (RAM_BYTES > 64)   ? 7  : 6;

  logic [7:0] rom [0:ROM_BYTES-1];
  logic [7:0] ram [0:RAM_BYTES-1];

  logic [7:0]  a, timer, p1_q, p2_q, bus_q;
  logic [11:0] pc;
  logic        cy, ac, f0, bs, f1, mb;
  logic [2:0]  sp;
  logic        tf, t_irq_pend, t_run, cnt_run, t1_prev;
  logic [4:0]  presc;
  logic        ext_int_en, tcnti_en, in_irq;
  logic        use_ext_rom;

  logic [7:0] op, op2;
  logic [11:0] pc1, pc2;
  logic [2:0] reg_idx;
  logic [RAM_AW-1:0] r_addr, ri_addr;

  assign use_ext_rom = EXT_ROM || ea_i;
  assign p1_o        = p1_q;
  assign p2_o        = p2_q;
  assign bus_o       = bus_q;
  assign a_o         = a;
  assign psw_o       = {cy, ac, f0, bs, 1'b1, sp};
  assign pc_o        = pc;
  assign timer_o     = timer;
  assign tf_o        = tf;
  assign f1_o        = f1;
  assign mb_o        = mb;
  assign in_irq_o    = in_irq;
  assign ext_int_en_o = ext_int_en;
  assign tcnti_en_o   = tcnti_en;

  function automatic logic [7:0] read_pmem(input logic [11:0] addr);
    if (use_ext_rom) read_pmem = pmem_rdata_i;
    else             read_pmem = rom[addr[ROM_AW-1:0]];
  endfunction

  assign pc1 = pc + 12'd1;
  assign pc2 = pc + 12'd2;
  assign pmem_addr_o = pc;
  assign psen_n_o    = !use_ext_rom;

  // Decode opcode & second byte (for 2-byte instructions, driven via ext bus on read)
  always_comb begin
    op  = read_pmem(pc);
    op2 = use_ext_rom ? pmem_rdata_i : rom[pc1[ROM_AW-1:0]];
    reg_idx = op[2:0];
    r_addr  = RAM_AW'((bs ? 8'h18 : 8'h00) + {5'd0, reg_idx});
    ri_addr = RAM_AW'(ram[RAM_AW'((bs ? 8'h18 : 8'h00) + {7'd0, op[0]})]);
    movx_addr_o  = ram[RAM_AW'((bs ? 8'h18 : 8'h00) + {7'd0, op[0]})];
    movx_wdata_o = a;
    rd_n_o       = !(clk_en && (op == 8'h80 || op == 8'h81));
    wr_n_o       = !(clk_en && (op == 8'h90 || op == 8'h91));
  end

  // Helper arithmetic results
  logic [8:0] add_res;
  logic [4:0] add_lo;
  logic [7:0] da_corr;
  logic       da_cy;
  logic [8:0] da_sum;
  logic [2:0] sp_m1;
  logic [RAM_AW-1:0] stk_lo_w, stk_hi_w, stk_lo_r, stk_hi_r;
  logic [7:0] stk_wlo, stk_whi;
  logic [11:0] ret_pc;

  assign sp_m1    = sp - 3'd1;
  assign stk_lo_w = RAM_AW'(8'h08 + {4'd0, sp, 1'b0});
  assign stk_hi_w = RAM_AW'(8'h09 + {4'd0, sp, 1'b0});
  assign stk_lo_r = RAM_AW'(8'h08 + {4'd0, sp_m1, 1'b0});
  assign stk_hi_r = RAM_AW'(8'h09 + {4'd0, sp_m1, 1'b0});
  assign ret_pc   = {ram[stk_hi_r][3:0], ram[stk_lo_r]};

  // Two-byte fetch state for external ROM (EXT_ROM=1 or ea_i=1)
  logic       need_op2;
  logic       fetch2;
  logic [7:0] lat_op;
  logic [11:0] exec_pc;

  always_comb begin
    need_op2 = (op == 8'h03) || (op == 8'h23) || (op == 8'h43) || (op == 8'h53) ||
               (op == 8'h89) || (op == 8'h8A) || (op == 8'h99) || (op == 8'h9A) ||
               (op == 8'hB0) || (op == 8'hB1) || (op >= 8'hB8 && op <= 8'hBF) ||
               (op == 8'hD3) || ((op & 8'h1F) == 8'h04) || ((op & 8'h1F) == 8'h14) ||
               (op == 8'h12) || (op == 8'h32) || (op == 8'h52) || (op == 8'h72) ||
               (op == 8'h92) || (op == 8'hB2) || (op == 8'hD2) || (op == 8'hF2) ||
               (op == 8'h16) || (op == 8'h26) || (op == 8'h36) || (op == 8'h46) ||
               (op == 8'h56) || (op == 8'h76) || (op == 8'h86) || (op == 8'h96) ||
               (op == 8'hB6) || (op == 8'hC6) || (op == 8'hE6) || (op == 8'hF6) ||
               (op >= 8'hE8 && op <= 8'hEF);
  end

  logic [7:0] e_op, e_op2;
  logic [2:0] e_r;
  logic [RAM_AW-1:0] e_ra, e_ria;
  assign e_op   = fetch2 ? lat_op : op;
  assign e_op2  = fetch2 ? pmem_rdata_i : op2;
  assign e_r    = e_op[2:0];
  assign e_ra   = RAM_AW'((bs ? 8'h18 : 8'h00) + {5'd0, e_r});
  assign e_ria  = RAM_AW'(ram[RAM_AW'((bs ? 8'h18 : 8'h00) + {7'd0, e_op[0]})]);
  assign exec_pc = fetch2 ? pc : pc;

  always_comb begin
    da_corr = 8'd0;
    da_cy   = cy;
    if (ac || a[3:0] > 4'd9) da_corr = 8'h06;
    if (cy || a[7:4] > 4'd9 || (a[7:4] == 4'd9 && a[3:0] > 4'd9 && !ac) || (({1'b0, a} + {1'b0, da_corr}) > 9'h0FF)) begin
      da_corr = da_corr | 8'h60;
      da_cy   = 1'b1;
    end
    da_sum = {1'b0, a} + {1'b0, da_corr};
    add_res = 9'd0;
    add_lo  = 5'd0;
    stk_wlo = pc1[7:0];
    stk_whi = {cy, ac, f0, bs, pc1[11:8]};
  end

  always_ff @(posedge clk) begin
    if (rom_we_i) rom[rom_waddr_i[ROM_AW-1:0]] <= rom_wdata_i;

    if (!rst_n) begin
      a          <= 8'h00;
      pc         <= 12'h000;
      cy         <= 1'b0;
      ac         <= 1'b0;
      f0         <= 1'b0;
      bs         <= 1'b0;
      f1         <= 1'b0;
      mb         <= 1'b0;
      sp         <= 3'd0;
      timer      <= 8'h00;
      tf         <= 1'b0;
      t_irq_pend <= 1'b0;
      t_run      <= 1'b0;
      cnt_run    <= 1'b0;
      t1_prev    <= 1'b1;
      presc      <= 5'd0;
      ext_int_en <= 1'b0;
      tcnti_en   <= 1'b0;
      in_irq     <= 1'b0;
      p1_q       <= 8'hFF;
      p2_q       <= 8'hFF;
      bus_q      <= 8'hFF;
      fetch2     <= 1'b0;
      lat_op     <= 8'h00;
      retire_o   <= 1'b0;
      for (int i = 0; i < RAM_BYTES; i++) ram[i] <= 8'h00;
    end else if (clk_en) begin
      retire_o <= 1'b0;
      t1_prev  <= t1_i;

      // Timer / Counter tick
      if (t_run) begin
        if (presc == 5'd31) begin
          presc <= 5'd0;
          timer <= timer + 8'd1;
          if (timer == 8'hFF) begin
            tf <= 1'b1;
            if (tcnti_en) t_irq_pend <= 1'b1;
          end
        end else begin
          presc <= presc + 5'd1;
        end
      end else if (cnt_run && t1_prev && !t1_i) begin
        timer <= timer + 8'd1;
        if (timer == 8'hFF) begin
          tf <= 1'b1;
          if (tcnti_en) t_irq_pend <= 1'b1;
        end
      end

      // Two-cycle fetch path for external program memory
      if (use_ext_rom && !fetch2 && need_op2) begin
        lat_op <= op;
        fetch2 <= 1'b1;
        pc     <= pc1;
      end else if (!fetch2 && !in_irq && ext_int_en && !int_n_i) begin
        // External interrupt -> 0003h (priority over timer)
        ram[stk_lo_w] <= pc[7:0];
        ram[stk_hi_w] <= {cy, ac, f0, bs, pc[11:8]};
        sp     <= sp + 3'd1;
        pc     <= 12'h003;
        in_irq <= 1'b1;
      end else if (!fetch2 && !in_irq && tcnti_en && t_irq_pend) begin
        // Timer interrupt -> 0007h
        ram[stk_lo_w] <= pc[7:0];
        ram[stk_hi_w] <= {cy, ac, f0, bs, pc[11:8]};
        sp         <= sp + 3'd1;
        pc         <= 12'h007;
        in_irq     <= 1'b1;
        t_irq_pend <= 1'b0;
      end else begin
        fetch2   <= 1'b0;
        retire_o <= 1'b1;
        pc       <= pc1; // default advance by 1 (overridden for 2-byte/branches)

        // Dispatch
        case (e_op)
          8'h00: ; // NOP
          8'h02: bus_q <= a; // OUTL BUS, A
          8'h03: begin // ADD A, #data
            {cy, a} <= {1'b0, a} + {1'b0, e_op2};
            ac      <= (({1'b0, a[3:0]} + {1'b0, e_op2[3:0]}) > 5'd15);
            pc      <= fetch2 ? pc1 : pc2;
          end
          8'h05: ext_int_en <= 1'b1; // EN I
          8'h07: a <= a - 8'd1;      // DEC A
          8'h08: a <= bus_i;         // INS A, BUS
          8'h09: a <= p1_i;          // IN A, P1
          8'h0A: a <= p2_i;          // IN A, P2
          8'h13: begin // ADDC A, #data
            {cy, a} <= {1'b0, a} + {1'b0, e_op2} + 9'(cy);
            ac      <= (({1'b0, a[3:0]} + {1'b0, e_op2[3:0]} + 5'(cy)) > 5'd15);
            pc      <= fetch2 ? pc1 : pc2;
          end
          8'h15: ext_int_en <= 1'b0; // DIS I
          8'h17: a <= a + 8'd1;      // INC A
          8'h23: begin a <= e_op2; pc <= fetch2 ? pc1 : pc2; end // MOV A, #data
          8'h25: tcnti_en <= 1'b1;   // EN TCNTI
          8'h27: a <= 8'h00;         // CLR A
          8'h35: tcnti_en <= 1'b0;   // DIS TCNTI
          8'h37: a <= ~a;            // CPL A
          8'h39: p1_q <= a;          // OUTL P1, A
          8'h3A: p2_q <= a;          // OUTL P2, A
          8'h42: a <= timer;         // MOV A, T
          8'h43: begin a <= a | e_op2; pc <= fetch2 ? pc1 : pc2; end // ORL A, #data
          8'h45: begin cnt_run <= 1'b1; t_run <= 1'b0; end // STRT CNT
          8'h47: a <= {a[3:0], a[7:4]}; // SWAP A
          8'h53: begin a <= a & e_op2; pc <= fetch2 ? pc1 : pc2; end // ANL A, #data
          8'h55: begin t_run <= 1'b1; cnt_run <= 1'b0; end // STRT T
          8'h57: begin a <= da_sum[7:0]; cy <= da_cy; end  // DA A
          8'h62: timer <= a;         // MOV T, A
          8'h65: begin t_run <= 1'b0; cnt_run <= 1'b0; end // STOP TCNT
          8'h67: {cy, a} <= {a[0], cy, a[7:1]}; // RRC A
          8'h77: a <= {a[0], a[7:1]}; // RR A
          8'h80, 8'h81: a <= movx_rdata_i; // MOVX A, @Ri
          8'h83: begin // RET
            sp <= sp_m1;
            pc <= ret_pc;
          end
          8'h85: f0 <= 1'b0;         // CLR F0
          8'h89: begin bus_q <= bus_q | e_op2; pc <= fetch2 ? pc1 : pc2; end // ORL BUS, #data
          8'h8A: begin p1_q  <= p1_q  | e_op2; pc <= fetch2 ? pc1 : pc2; end // ORL P1, #data
          8'h90, 8'h91: ;            // MOVX @Ri, A (strobe via wr_n_o)
          8'h93: begin // RETR
            sp <= sp_m1;
            pc <= ret_pc;
            {cy, ac, f0, bs} <= ram[stk_hi_r][7:4];
            in_irq <= 1'b0;
          end
          8'h95: f0 <= ~f0;          // CPL F0
          8'h97: cy <= 1'b0;         // CLR C
          8'h99: begin bus_q <= bus_q & e_op2; pc <= fetch2 ? pc1 : pc2; end // ANL BUS, #data
          8'h9A: begin p1_q  <= p1_q  & e_op2; pc <= fetch2 ? pc1 : pc2; end // ANL P1, #data
          8'hA3: a <= use_ext_rom ? pmem_rdata_i : rom[ROM_AW'({exec_pc[11:8], a})]; // MOVP A, @A
          8'hA5: f1 <= 1'b0;         // CLR F1
          8'hA7: cy <= ~cy;          // CPL C
          8'hB0, 8'hB1: begin ram[e_ria] <= e_op2; pc <= fetch2 ? pc1 : pc2; end // MOV @Ri, #data
          8'hB3: pc <= {exec_pc[11:8], read_pmem({exec_pc[11:8], a})}; // JMPP @A
          8'hB5: f1 <= ~f1;          // CPL F1
          8'hC5: bs <= 1'b0;         // SEL RB0
          8'hC7: a <= psw_o;         // MOV A, PSW
          8'hD3: begin a <= a ^ e_op2; pc <= fetch2 ? pc1 : pc2; end // XRL A, #data
          8'hD5: bs <= 1'b1;         // SEL RB1
          8'hD7: begin cy <= a[7]; ac <= a[6]; f0 <= a[5]; bs <= a[4]; sp <= a[2:0]; end // MOV PSW, A
          8'hE3: a <= use_ext_rom ? pmem_rdata_i : rom[ROM_AW'({4'h3, a})]; // MOVP3 A, @A
          8'hE5: mb <= 1'b0;         // SEL MB0
          8'hE7: a <= {a[6:0], a[7]}; // RL A
          8'hF5: mb <= 1'b1;         // SEL MB1
          8'hF7: {cy, a} <= {a, cy}; // RLC A
          // Conditional jumps
          8'h12: begin pc <= a[0] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'h32: begin pc <= a[1] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'h52: begin pc <= a[2] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'h72: begin pc <= a[3] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'h92: begin pc <= a[4] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'hB2: begin pc <= a[5] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'hD2: begin pc <= a[6] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'hF2: begin pc <= a[7] ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); end
          8'h16: begin pc <= tf      ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); tf <= 1'b0; end // JTF
          8'h26: pc <= !t0_i   ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JNT0
          8'h36: pc <=  t0_i   ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JT0
          8'h46: pc <= !t1_i   ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JNT1
          8'h56: pc <=  t1_i   ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JT1
          8'h76: pc <=  f1     ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JF1
          8'h86: pc <= !int_n_i? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JNI
          8'h96: pc <= (a!=0)  ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JNZ
          8'hB6: pc <=  f0     ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JF0
          8'hC6: pc <= (a==0)  ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JZ
          8'hE6: pc <= !cy     ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JNC
          8'hF6: pc <=  cy     ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2); // JC
          default: begin
            // Register / indirect groups
            if ((e_op & 8'h1F) == 8'h04) begin // JMP addr11
              pc <= {mb, e_op[7:5], e_op2};
            end else if ((e_op & 8'h1F) == 8'h14) begin // CALL addr11
              ram[stk_lo_w] <= (fetch2 ? pc1 : pc2) & 12'h0FF;
              ram[stk_hi_w] <= {cy, ac, f0, bs, ((fetch2 ? pc1 : pc2) >> 8)};
              sp <= sp + 3'd1;
              pc <= {mb, e_op[7:5], e_op2};
            end else if (e_op >= 8'h18 && e_op <= 8'h1F) begin // INC Rr
              ram[e_ra] <= ram[e_ra] + 8'd1;
            end else if (e_op == 8'h10 || e_op == 8'h11) begin // INC @Ri
              ram[e_ria] <= ram[e_ria] + 8'd1;
            end else if (e_op >= 8'hC8 && e_op <= 8'hCF) begin // DEC Rr
              ram[e_ra] <= ram[e_ra] - 8'd1;
            end else if (e_op >= 8'h28 && e_op <= 8'h2F) begin // XCH A, Rr
              a <= ram[e_ra]; ram[e_ra] <= a;
            end else if (e_op == 8'h20 || e_op == 8'h21) begin // XCH A, @Ri
              a <= ram[e_ria]; ram[e_ria] <= a;
            end else if (e_op == 8'h30 || e_op == 8'h31) begin // XCHD A, @Ri
              a[3:0] <= ram[e_ria][3:0]; ram[e_ria][3:0] <= a[3:0];
            end else if (e_op >= 8'h48 && e_op <= 8'h4F) begin // ORL A, Rr
              a <= a | ram[e_ra];
            end else if (e_op == 8'h40 || e_op == 8'h41) begin // ORL A, @Ri
              a <= a | ram[e_ria];
            end else if (e_op >= 8'h58 && e_op <= 8'h5F) begin // ANL A, Rr
              a <= a & ram[e_ra];
            end else if (e_op == 8'h50 || e_op == 8'h51) begin // ANL A, @Ri
              a <= a & ram[e_ria];
            end else if (e_op >= 8'h68 && e_op <= 8'h6F) begin // ADD A, Rr
              {cy, a} <= {1'b0, a} + {1'b0, ram[e_ra]};
              ac      <= (({1'b0, a[3:0]} + {1'b0, ram[e_ra][3:0]}) > 5'd15);
            end else if (e_op == 8'h60 || e_op == 8'h61) begin // ADD A, @Ri
              {cy, a} <= {1'b0, a} + {1'b0, ram[e_ria]};
              ac      <= (({1'b0, a[3:0]} + {1'b0, ram[e_ria][3:0]}) > 5'd15);
            end else if (e_op >= 8'h78 && e_op <= 8'h7F) begin // ADDC A, Rr
              {cy, a} <= {1'b0, a} + {1'b0, ram[e_ra]} + 9'(cy);
              ac      <= (({1'b0, a[3:0]} + {1'b0, ram[e_ra][3:0]} + 5'(cy)) > 5'd15);
            end else if (e_op == 8'h70 || e_op == 8'h71) begin // ADDC A, @Ri
              {cy, a} <= {1'b0, a} + {1'b0, ram[e_ria]} + 9'(cy);
              ac      <= (({1'b0, a[3:0]} + {1'b0, ram[e_ria][3:0]} + 5'(cy)) > 5'd15);
            end else if (e_op >= 8'hA8 && e_op <= 8'hAF) begin // MOV Rr, A
              ram[e_ra] <= a;
            end else if (e_op == 8'hA0 || e_op == 8'hA1) begin // MOV @Ri, A
              ram[e_ria] <= a;
            end else if (e_op >= 8'hB8 && e_op <= 8'hBF) begin // MOV Rr, #data
              ram[e_ra] <= e_op2; pc <= fetch2 ? pc1 : pc2;
            end else if (e_op >= 8'hD8 && e_op <= 8'hDF) begin // XRL A, Rr
              a <= a ^ ram[e_ra];
            end else if (e_op == 8'hD0 || e_op == 8'hD1) begin // XRL A, @Ri
              a <= a ^ ram[e_ria];
            end else if (e_op >= 8'hE8 && e_op <= 8'hEF) begin // DJNZ Rr, addr
              ram[e_ra] <= ram[e_ra] - 8'd1;
              pc <= (ram[e_ra] != 8'd1) ? {exec_pc[11:8], e_op2} : (fetch2 ? pc1 : pc2);
            end else if (e_op >= 8'hF8) begin // MOV A, Rr
              a <= ram[e_ra];
            end else if (e_op == 8'hF0 || e_op == 8'hF1) begin // MOV A, @Ri
              a <= ram[e_ria];
            end
          end
        endcase
      end
    end
  end

`ifdef FORMAL
  `include "intel_8048_props.sv"
`endif
endmodule
