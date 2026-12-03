`timescale 1ns/1ps
// Native-bus Intel 8080: one clk edge per T state (phi1/phi2 abstraction, spec/spec.md
// "Native bus top"). The architectural engine is the functional core intel_8080, stepped
// one bus transaction per machine cycle; this module adds the T1/T2/TW/T3/T4/T5/TI/TH/TWH
// sequencer and the pin-level interface. The T-state counts come from the manual state
// table (pp. 2-16..2-19, spec/timing_table.md); they are not a retirement delay: every
// machine cycle is a real bus cycle whose transfer completes the core step.
module intel_8080_native (
    input  logic        clk,
    input  logic        reset_i,   // RESET pin, active high, >= 3 clocks (manual p. 2-14)
    input  logic        ready_i,
    input  logic        hold_i,
    input  logic        int_i,
    input  logic [7:0]  d_i,       // data bus input (read data, interrupt instruction)
    output logic [15:0] a_o,       // A15..A0
    output logic        a_oe_o,    // 0 while the address bus floats (HOLD acknowledged)
    output logic [7:0]  d_o,       // data bus output (status in T1, write data)
    output logic        d_oe_o,    // 1 while the CPU drives the data bus
    output logic        sync_o,
    output logic        dbin_o,
    output logic        wr_n_o,    // active low
    output logic        wait_o,
    output logic        hlda_o,
    output logic        inte_o,
    // Observation (not chip pins): architectural state of the shared core and T state.
    output logic [3:0]  tstate_o,
    output logic        retire_o,
    output logic [15:0] pc_o, sp_o,
    output logic [55:0] regs_o,
    output logic [7:0]  flags_o
);
  typedef enum logic [3:0] {S_RST, S_T1, S_T2, S_TW, S_T3, S_T4, S_T5, S_TI, S_TH, S_TWH} ts_t;
  ts_t ts;
  assign tstate_o = ts;

  // ---- core instance ------------------------------------------------------------------
  logic core_step, reset_q, int_q;
  logic [7:0] core_rdata;
  logic c_req, c_write, c_io, c_intack, c_hlda, c_halted, c_fault, unused_core;
  logic [15:0] c_addr;
  logic [7:0] c_wdata, c_status;
  intel_8080 core (
      .clk(clk), .rst_n(!reset_q), .bus_ready_i(core_step), .bus_rdata_i(core_rdata),
      .int_i(int_q), .hold_i(1'b0), .bus_req_o(c_req), .bus_write_o(c_write),
      .bus_io_o(c_io), .bus_intack_o(c_intack), .bus_addr_o(c_addr), .bus_wdata_o(c_wdata),
      .bus_status_o(c_status), .inte_o(inte_o), .hlda_o(c_hlda), .halted_o(c_halted),
      .retire_o(retire_o), .fault_o(c_fault), .pc_o(pc_o), .sp_o(sp_o), .regs_o(regs_o),
      .flags_o(flags_o));
  assign unused_core = c_io ^ c_intack ^ c_hlda ^ c_fault;

  // ---- T-state counts from the manual state table (pp. 2-16..2-19) -------------------
  // Same alias boundary as the functional core (spec ledger): the 12 undocumented bytes
  // take the timing of the encoding they execute as.
  function automatic logic [7:0] canon(input logic [7:0] b);
    case (b)
      8'h08,8'h10,8'h18,8'h20,8'h28,8'h30,8'h38: canon = 8'h00;
      8'hcb: canon = 8'hc3;
      8'hd9: canon = 8'hc9;
      8'hdd,8'hed,8'hfd: canon = 8'hcd;
      default: canon = b;
    endcase
  endfunction
  // M1 is 5 states (T4 and T5 used) for MOV r,r, SPHL, PCHL, INR/DCR r, INX/DCX, PUSH, RST,
  // Ccc/CALL and Rcc; every other M1 is 4 states.
  function automatic logic m1_five(input logic [7:0] b);
    logic [7:0] c;
    c = canon(b);
    m1_five = (c[7:6]==2'b01 && c != 8'h76 && c[5:3] != 3'd6 && c[2:0] != 3'd6) ||
        c == 8'hf9 || c == 8'he9 ||
        (c[7:6]==2'b00 && (c[2:0]==3'd3 || ((c[2:0]==3'd4 || c[2:0]==3'd5) && c[5:3] != 3'd6))) ||
        (c[7:6]==2'b11 && (c[2:0]==3'd0 || c[2:0]==3'd4 || c[2:0]==3'd5 || c[2:0]==3'd7));
  endfunction
  // ASSUMPTION: alias encodings use canonical timing; address held during DAD idle cycles;
  // INT sampling edge, HOLD resume and halt-cycle details are in the spec/spec.md native ledger.
  // DAD: M2 and M3 are internal cycles without SYNC or memory access (note 8, p. 2-20).
  function automatic logic is_dad(input logic [7:0] b);
    is_dad = (b & 8'hcf) == 8'h09;
  endfunction

  // ---- sequencer state ----------------------------------------------------------------
  logic [15:0] a_q;
  logic [7:0] wd_q, st_q, rdata_q, op_q;
  logic wr_cyc, m1_cyc, halt_cyc, halt_seen, n5_q, dad_q, hold_lat, hlda_q, float_q;
  logic idle_pend, resume_halt, ei_blk_q;
  logic [1:0] cyc_ext, ext_left;
  logic [2:0] mc, idle_ti;

  // T1 view: the core is either parked in a bus-request state (live fields) or has just
  // finished an instruction and sits in BOUNDARY, where the next cycle is predicted with the
  // same condition the core evaluates at BOUNDARY (INT, INTE, EI delay, halted).
  logic ei_eff, irq_la, halt_new, t1_m1, t1_wr;
  logic [7:0] t1_status;
  assign ei_eff = retire_o ? (op_q == 8'hfb) : ei_blk_q;
  assign irq_la = int_q && inte_o && !ei_eff;
  assign halt_new = c_halted && !c_req && !halt_seen;
  always_comb begin
    if (c_req) t1_status = c_status;
    else if (halt_new) t1_status = 8'h8a;
    else if (irq_la) t1_status = c_halted ? 8'h2b : 8'h23;
    else t1_status = 8'ha2;
  end
  assign t1_m1 = t1_status[5];
  assign t1_wr = c_req && c_write;

  // ---- core stepping ------------------------------------------------------------------
  // The core transfers on the edge where core_step is high. M1 steps at the second-to-last
  // state (T3 for 4-state M1, T4 for 5-state M1, M3 T2 for DAD) so its internal DECODE and
  // BOUNDARY clocks fall inside T4/T5/idle states. Other cycles step at their last state
  // (T3, or T5 for the XTHL write).
  logic [7:0] canon_d;
  assign canon_d = canon(d_i);
  always_comb begin
    core_step = 1'b0;
    case (ts)
      S_T3: core_step = m1_cyc ? (!m1_five(d_i) && !is_dad(canon_d)) : (cyc_ext == 2'd0);
      S_T4: core_step = m1_cyc && n5_q && !dad_q;
      S_T5: core_step = !m1_cyc;
      S_TI: core_step = idle_ti == 3'd5;
      default: ;
    endcase
    core_rdata = ts == S_T3 ? d_i : rdata_q;
  end

  // ---- pins ---------------------------------------------------------------------------
  logic rd_win, wr_win;
  assign rd_win = !wr_cyc && !halt_cyc && (ts == S_T2 || ts == S_TW || ts == S_T3);
  assign wr_win = wr_cyc && (ts == S_TW || ts == S_T3);
  assign sync_o = ts == S_T1;
  assign dbin_o = rd_win;
  assign wr_n_o = !wr_win;
  assign wait_o = ts == S_TW || ts == S_TWH;
  assign hlda_o = hlda_q;
  assign a_o = ts == S_T1 ? c_addr : a_q;
  assign a_oe_o = !float_q;
  assign d_o = ts == S_T1 ? t1_status : wd_q;
  assign d_oe_o = !float_q && (ts == S_T1 ||
      (wr_cyc && (ts == S_T2 || ts == S_TW || ts == S_T3 || ts == S_T4 || ts == S_T5 || ts == S_TH)));

  // ---- sequencer ----------------------------------------------------------------------
  logic cycle_done;
  logic [1:0] ext_now;
  assign ext_now = m1_cyc ? (m1_five(d_i) ? 2'd2 : 2'd1) : cyc_ext;
  assign cycle_done = (ts == S_T3 && ext_now == 2'd0) || (ts == S_T4 && ext_left == 2'd1) || ts == S_T5;

  always_ff @(posedge clk) begin
    reset_q <= reset_i;
    int_q <= int_i;
    float_q <= hlda_q;
    if (retire_o) ei_blk_q <= op_q == 8'hfb;
    if (reset_q) begin
      ts <= S_RST;
      a_q <= 16'h0000; wd_q <= 8'h00; st_q <= 8'h00; rdata_q <= 8'h00; op_q <= 8'h00;
      wr_cyc <= 1'b0; m1_cyc <= 1'b0; halt_cyc <= 1'b0; halt_seen <= 1'b0;
      n5_q <= 1'b0; dad_q <= 1'b0; hold_lat <= 1'b0; hlda_q <= 1'b0; float_q <= 1'b0;
      idle_pend <= 1'b0; resume_halt <= 1'b0; ei_blk_q <= 1'b0;
      cyc_ext <= 2'd0; ext_left <= 2'd0; mc <= 3'd0; idle_ti <= 3'd0;
    end else begin
      case (ts)
        S_RST: ts <= S_T1;
        S_T1: begin
          a_q <= c_addr; wd_q <= c_wdata; st_q <= t1_status; wr_cyc <= t1_wr;
          m1_cyc <= t1_m1; halt_cyc <= halt_new; halt_seen <= halt_new;
          mc <= t1_m1 ? 3'd1 : mc + 3'd1;
          cyc_ext <= (!t1_m1 && op_q == 8'he3 && mc == 3'd4) ? 2'd2 : 2'd0;
          ts <= S_T2;
        end
        S_T2, S_TW: begin
          if (halt_cyc) ts <= S_TWH;
          else if (ready_i) begin
            ts <= S_T3;
            // HOLD accepted when READY, HOLD and phi2 coincide in T2 (p. 2-13).
            if (hold_i) begin hold_lat <= 1'b1; if (!wr_cyc) hlda_q <= 1'b1; end
          end else ts <= S_TW;
        end
        S_T3, S_T4, S_T5: begin
          if (ts == S_T3) begin
            rdata_q <= d_i;
            if (m1_cyc) begin
              op_q <= canon_d; n5_q <= m1_five(d_i); dad_q <= is_dad(canon_d);
            end
            ext_left <= ext_now;
            if (hold_lat && wr_cyc) hlda_q <= 1'b1;
          end else if (ts == S_T4) ext_left <= 2'd1;
          if (cycle_done) begin
            idle_pend <= m1_cyc && (ts == S_T3 ? is_dad(canon_d) : dad_q);
            if (hold_lat) begin ts <= S_TH; hold_lat <= 1'b0; resume_halt <= 1'b0; end
            else if (m1_cyc && dad_q) begin ts <= S_TI; idle_ti <= 3'd1; end
            else ts <= S_T1;
          end else ts <= ts == S_T3 ? S_T4 : S_T5;
        end
        S_TI: begin
          if ((idle_ti == 3'd2 || idle_ti == 3'd5) && hold_i) begin hold_lat <= 1'b1; hlda_q <= 1'b1; end
          if (idle_ti == 3'd3) begin
            idle_ti <= 3'd4;
            if (hold_lat) begin ts <= S_TH; hold_lat <= 1'b0; resume_halt <= 1'b0; end
          end else if (idle_ti == 3'd6) begin
            idle_pend <= 1'b0;
            if (hold_lat) begin ts <= S_TH; hold_lat <= 1'b0; resume_halt <= 1'b0; end
            else ts <= S_T1;
          end else idle_ti <= idle_ti + 3'd1;
        end
        S_TH: begin
          if (!hold_i) begin
            hlda_q <= 1'b0; float_q <= 1'b0;
            resume_halt <= 1'b0;
            ts <= resume_halt ? S_TWH : idle_pend ? S_TI : S_T1;
          end
        end
        S_TWH: begin
          if (hold_i) begin hlda_q <= 1'b1; resume_halt <= 1'b1; ts <= S_TH; end
          else if (c_req || irq_la) ts <= S_T1;
        end
        default: ts <= S_T1;
      endcase
    end
  end

  logic unused_ok;
  assign unused_ok = unused_core ^ (^st_q);
`ifdef FORMAL
  `include "intel_8080_native_props.sv"
`endif
endmodule
