// Am29027 arithmetic accelerator — top module.
//
// Transaction-level model per the datasheet (Pub# 09114 Rev. C):
// 13 transaction requests gated by DREQT1·BINV·¬DREQ, registered
// CDA/DRDY/DERR/EXCP responses (Appendix D figures D1-D4), the
// register set (R/S/R-Temp/S-Temp/F/I/I-Temp, RF0-RF7 with precision
// bits, mode/status/flag/precision registers), flow-through and
// pipeline operation sequencing (2-stage ops, 3-stage MAC with the
// following-instruction T source, invalidation rules), save-state
// sequencing, halt-on-error, and asynchronous reset (status cleared,
// mode/operand registers retained — spec assumption ledger).
//
// The Python oracle (scripts/generate_oracle.py) is the reference
// implementation; the cycle behavior mirrors its step() function.
// Next-state values are computed in an always_comb block and clocked
// in an always_ff block (single driver per register).

/* verilator lint_off UNUSED */
/* verilator lint_off IMPORTSTAR */
import amd_am29027_pkg::*;
/* verilator lint_on IMPORTSTAR */

module amd_am29027 (
    input  wire        clk_i,
    input  wire        reset_n_i,      // asynchronous, active-low
    // transaction request inputs (synchronous)
    input  wire        rw_i,
    input  wire [2:0]  opt_i,
    input  wire        dreqt1_i,
    input  wire        dreqt0_i,
    input  wire        dreq_i,
    input  wire        binv_i,
    // transaction status outputs (three-state, pad-split)
    output wire        cda_o,
    output wire        cda_oe_o,
    output wire        drdy_o,
    output wire        drdy_oe_o,
    output wire        derr_o,
    output wire        derr_oe_o,
    output wire        excp_o,
    output wire        excp_oe_o,
    output wire        mserr_o,        // tied low (model limit)
    // buses: R and I connect to the Am29000 data bus, S to the address
    // bus, F drives the data bus
    input  wire [31:0] r_i,
    input  wire [31:0] s_i,
    input  wire [31:0] i_i,
    output wire [31:0] f_o,
    output wire        f_oe_o,
    input  wire        slave_i,
    input  wire        oe_i
);

  // ------------------------------------------------------------ state
  logic [63:0] R_q, S_q, RT_q, ST_q;
  logic [63:0] Freg_q;             // full 64-bit result register
  logic [7:0][63:0] RF_q;                 // packed: element selects keep working,
  logic [31:0] I_q, IT_q;
  logic [63:0] mode_q;
  logic [10:0] status_q;   // {OPP,IVA,SVA,RVA,ES,ZEX,XEX,UEX,VEX,REX,IEX}
  logic [6:0]  flags_q;
  logic [31:0] prec_q;     // {ARL[31:24], reserved[23:8], RF precisions}
  logic        op_active_q;
  logic [3:0]  op_cycles_q;
  logic [31:0] op_instr_q;
  logic        dummy_q;
  logic        halted_q;
  logic        save_active_q;
  logic [4:0]  save_idx_q;
  logic        lsb_armed_q;
  logic        read_out_valid_q;
  logic [2:0]  read_out_opt_q;
  logic        last_valid_q;
  logic        last_rw_q;
  logic [2:0]  last_opt_q;

  // pipeline: slot 0 = newest (stage 1); slot 3 = deepest; age counts
  // the start events since entry
  logic [3:0][31:0] pipe_instr_q;         // and sv2v cannot carry bare unpacked
  logic [3:0]       pipe_valid_q;         // arrays into always @ sensitivity lists
  logic [3:0]       pipe_occ_q;           // slot occupied (valid or invalidated)
  logic [3:0]       pipe_mac_q;
  logic [3:0]       pipe_nt_q;            // needs T from the next instruction
  logic [3:0][1:0]  pipe_age_q;
  logic [3:0]       pipe_dep_q;           // depth: 0 => 2 stages, 1 => 3
  logic [3:0][63:0] pipe_tword_q;
  logic [3:0]       pipe_tprec_q;

  // pending direct writes for a DREQT0 start
  logic        pdr_v, pds_v, pdi_v;
  logic [63:0] pdr_q, pds_q;
  logic [31:0] pdi_q;

  // registered outputs
  logic cda_q, drdy_q, derr_q, excp_q, f_oe_q;
  logic [31:0] fbus_q;

  // ------------------------------------------------------------ mode
  function automatic modealu_t mode_fields(input logic [63:0] w);
    modealu_t m;
    m.rms  = w[16:14];
    m.mf   = w[13:12];
    m.ms   = w[11];
    m.bu   = w[9];
    m.bs   = w[8];
    m.su   = w[7];
    m.trp  = w[6];
    m.ap   = w[5];
    m.sat  = w[4];
    m.aff  = w[3:2];
    m.pff  = w[1:0];
    return m;
  endfunction

  function automatic logic mode_pl(input logic [63:0] w);
    return w[20];
  endfunction

  function automatic logic mode_he(input logic [63:0] w);
    return w[45];
  endfunction

  function automatic logic mode_ex(input logic [63:0] w);
    return w[46];
  endfunction

  function automatic logic [3:0] mode_mvtc(input logic [63:0] w);
    return w[43:40];
  endfunction

  function automatic logic [3:0] mode_matc(input logic [63:0] w);
    return w[39:36];
  endfunction

  function automatic logic [3:0] mode_pltc(input logic [63:0] w);
    return w[35:32];
  endfunction

  // ------------------------------------------------------------ instr
  function automatic logic        i_rf(input logic [31:0] w); return w[31]; endfunction
  function automatic logic [2:0]  i_rfs(input logic [31:0] w); return w[30:28]; endfunction
  function automatic logic [3:0]  i_pms(input logic [31:0] w); return w[27:24]; endfunction
  function automatic logic [3:0]  i_qms(input logic [31:0] w); return w[23:20]; endfunction
  function automatic logic [3:0]  i_tms(input logic [31:0] w); return w[19:16]; endfunction
  function automatic logic        i_ipr(input logic [31:0] w); return w[15]; endfunction
  function automatic logic        i_rpr(input logic [31:0] w); return w[14]; endfunction
  function automatic logic [1:0]  i_sip(input logic [31:0] w); return w[13:12]; endfunction
  function automatic logic [1:0]  i_siq(input logic [31:0] w); return w[11:10]; endfunction
  function automatic logic [1:0]  i_sit(input logic [31:0] w); return w[9:8]; endfunction
  function automatic logic [1:0]  i_sif(input logic [31:0] w); return w[7:6]; endfunction
  function automatic logic        i_ifi(input logic [31:0] w); return w[5]; endfunction
  function automatic logic [4:0]  i_co(input logic [31:0] w); return w[4:0]; endfunction

  function automatic logic mux_needs_r(input logic [31:0] w);
    return (i_pms(w) == 4'b0000) || (i_qms(w) == 4'b0001) ||
           (i_tms(w) == 4'b0000);
  endfunction

  function automatic logic mux_needs_s(input logic [31:0] w);
    return (i_pms(w) == 4'b0001) || (i_qms(w) == 4'b0000) ||
           (i_tms(w) == 4'b0001);
  endfunction

  // ------------------------------------------------------------ constants
  function automatic logic [63:0] fp_const_word(input logic [1:0] fam,
                                                input logic [3:0] sel);
    case ({fam, sel})
      {2'd0, 4'b0011}: return 64'h3FE0_0000_0000_0000;  // 0.5
      {2'd0, 4'b0100}: return 64'h3FF0_0000_0000_0000;  // 1
      {2'd0, 4'b0101}: return 64'h4000_0000_0000_0000;  // 2
      {2'd0, 4'b0110}: return 64'h4008_0000_0000_0000;  // 3
      {2'd0, 4'b0111}: return 64'h4009_21FB_5444_2D18;  // pi
      {2'd1, 4'b0011}: return 64'h4000_0000_0000_0000;
      {2'd1, 4'b0100}: return 64'h4080_0000_0000_0000;
      {2'd1, 4'b0101}: return 64'h4100_0000_0000_0000;
      {2'd1, 4'b0110}: return 64'h4140_0000_0000_0000;
      {2'd1, 4'b0111}: return 64'h4149_0FDA_A221_68C2;
      {2'd2, 4'b0011}: return 64'h4000_0000_0000_0000;
      {2'd2, 4'b0100}: return 64'h4010_0000_0000_0000;
      {2'd2, 4'b0101}: return 64'h4020_0000_0000_0000;
      {2'd2, 4'b0110}: return 64'h4028_0000_0000_0000;
      {2'd2, 4'b0111}: return 64'h4029_21FB_5444_2D18;
      {2'd3, 4'b0011}: return 64'h4080_0000_0000_0000;
      {2'd3, 4'b0100}: return 64'h4110_0000_0000_0000;
      {2'd3, 4'b0101}: return 64'h4120_0000_0000_0000;
      {2'd3, 4'b0110}: return 64'h4130_0000_0000_0000;
      {2'd3, 4'b0111}: return 64'h4132_43F6_A888_5A31;
      default: return 64'b0;
    endcase
  endfunction

  function automatic logic [63:0] int_const_word(input logic [3:0] sel);
    case (sel)
      4'b0011: return 64'hFFFF_FFFF_FFFF_FFFF;  // -1
      4'b0100: return 64'h0000_0000_0000_0001;
      4'b0101: return 64'h0000_0000_0000_0002;
      4'b0110: return 64'h0000_0000_0000_0003;
      4'b0111: return 64'h8000_0000_0000_0000;  // -2^63
      default: return 64'b0;
    endcase
  endfunction

  // ------------------------------------------------------------ mux
  function automatic logic [63:0] op_mux_w(input logic [3:0] sel,
                                           input logic is_int,
                                           input logic [1:0] fam);
    if (sel == 4'b0000) return R_q;
    if (sel == 4'b0001) return S_q;
    if (sel[3]) return RF_q[3'(sel[2:0])];
    if (is_int) return int_const_word(sel);
    return fp_const_word(fam, sel);
  endfunction

  function automatic logic op_mux_p(input logic [3:0] sel,
                                    input logic ipr);
    if (sel == 4'b0000 || sel == 4'b0001) return ipr;
    if (sel[3]) return prec_q[{2'b00, sel[2:0]}];
    return 1'b0;  // constants are double
  endfunction

  // These helpers take their state explicitly (pure functions): sv2v
  // turns a zero-argument function into one dummy-constant call, which
  // Yosys's frontend then tries to constant-evaluate against module
  // signals and rejects ("non-constant expression in constant
  // function"). Every call site passes the registered state.
  function automatic logic [31:0] pend_instr(input logic [10:0] st,
                                             input logic [31:0] iv,
                                             input logic [31:0] itv);
    return st[9] ? itv : iv;
  endfunction

  function automatic logic spec_complete(input logic [10:0] st,
                                         input logic [31:0] iv,
                                         input logic [31:0] itv);
    logic [31:0] w;
    w = pend_instr(st, iv, itv);
    if (!st[10]) return 1'b0;
    if (mux_needs_r(w) && !st[7]) return 1'b0;
    if (mux_needs_s(w) && !st[8]) return 1'b0;
    return 1'b1;
  endfunction

  function automatic logic [3:0] timer_for(input logic [31:0] w,
                                           input logic [63:0] mode);
    if (i_co(w) == 5'b11000) return mode_mvtc(mode);
    if (i_co(w) == 5'b01000) return mode_matc(mode);
    return mode_pltc(mode);
  endfunction

  // unmasked exception status: sticky bits vs the mode mask bits,
  // recomputed fresh (the reference model's unmasked_es())
  function automatic logic unmasked_es_f(input logic [10:0] st,
                                         input logic [63:0] mw);
    return (st[5] && !mw[27]) || (st[4] && !mw[26]) ||
           (st[3] && !mw[25]) || (st[2] && !mw[24]) ||
           (st[1] && !mw[23]) || (st[0] && !mw[22]);
  endfunction

  function automatic logic [31:0] save_word_val(input logic [4:0] idx);
    case (idx)
      5'd0: return I_q;
      5'd1: return IT_q;
      5'd2: return R_q[31:0];
      5'd3: return R_q[63:32];
      5'd4: return S_q[31:0];
      5'd5: return S_q[63:32];
      5'd6: return RT_q[31:0];
      5'd7: return RT_q[63:32];
      5'd8: return ST_q[31:0];
      5'd9: return ST_q[63:32];
      5'd10: return {21'b0, status_q};
      5'd11: return prec_q;
      5'd12: return RF_q[0][31:0];
      5'd13: return RF_q[0][63:32];
      5'd14: return RF_q[1][31:0];
      5'd15: return RF_q[1][63:32];
      5'd16: return RF_q[2][31:0];
      5'd17: return RF_q[2][63:32];
      5'd18: return RF_q[3][31:0];
      5'd19: return RF_q[3][63:32];
      5'd20: return RF_q[4][31:0];
      5'd21: return RF_q[4][63:32];
      5'd22: return RF_q[5][31:0];
      5'd23: return RF_q[5][63:32];
      5'd24: return RF_q[6][31:0];
      5'd25: return RF_q[6][63:32];
      5'd26: return RF_q[7][31:0];
      5'd27: return RF_q[7][63:32];
      5'd28: return mode_q[31:0];
      5'd29: return mode_q[63:32];
      default: return 32'b0;
    endcase
  endfunction

  // ------------------------------------------------------------ pure control
  // Control signals derived from state + inputs only (no dependence on
  // the ALU result), so the ALU context selection stays acyclic.
  logic ft_complete_c;
  logic op_active_eff;
  logic valid_req_c;
  logic accept_c;
  logic start_direct_c;
  logic start_pend_c;
  logic pl_starting_c;
  logic [2:0] acc_opt_c;
  always_comb begin
    valid_req_c = dreqt1_i && binv_i && !dreq_i && !slave_i;
    ft_complete_c = op_active_q && !mode_pl(mode_q) && (op_cycles_q <= 4'd1);
    // the oracle clears op_active at the top of every cycle in pipeline
    // mode, before request handling sees it: back-to-back starts are
    // accepted and the leftover op_active never gates a transaction
    op_active_eff = op_active_q && !ft_complete_c && !mode_pl(mode_q);
    accept_c = 1'b0;
    acc_opt_c = 3'b0;
    if (valid_req_c && !rw_i) begin
      if (!halted_q && (cda_q == 1'b0)) begin
        accept_c = 1'b1;
        acc_opt_c = opt_i;
      end
    end
    start_direct_c = 1'b0;
    if (accept_c && dreqt0_i && !op_active_eff &&
        (acc_opt_c == 3'b000 || acc_opt_c == 3'b001 ||
         acc_opt_c == 3'b010 || acc_opt_c == 3'b110)) begin
      start_direct_c = 1'b1;
    end
    // (op_active_eff already accounts for a completion at this edge)
    start_pend_c = 1'b0;
    if (!op_active_eff && !start_direct_c && status_q[10] &&
        spec_complete(status_q, I_q, IT_q) && !halted_q) begin
      start_pend_c = 1'b1;
    end
    pl_starting_c = (start_direct_c || start_pend_c) && mode_pl(mode_q);
  end

  // ------------------------------------------------------------ ALU ctx
  // context selection: pipeline delivery (matured deepest entry at a
  // start event) > flow-through completion (timer expiry) > idle (I_q)
  logic dlv_matured;    // deepest entry delivers at this start
  logic [1:0] dlv_idx;
  logic [31:0] ctx_instr;
  logic ctx_is_pipe;
  logic [1:0] ctx_fam;
  logic q_is_int;      // the Q port reads the integer constant store
  instr_t alu_instr;
  modealu_t alu_mode;
  logic [63:0] alu_pw, alu_qw, alu_tw;
  logic alu_pp, alu_qp, alu_tp;
  logic alu_tov_v;
  logic [63:0] alu_tov_w;
  logic alu_tov_p;
  alres_t alu_res;

  // deepest occupied entry (delivery candidate): the reference model
  // pops the deepest entry regardless of validity — an invalidated
  // entry still consumes the delivery slot, it just produces no update
  always_comb begin
    dlv_idx = 2'd0;
    dlv_matured = 1'b0;
    if (pipe_occ_q[3]) begin
      dlv_idx = 2'd3;
      dlv_matured = (32'(pipe_age_q[3]) + 32'd1) >=
                    (pipe_dep_q[3] ? 32'd3 : 32'd2);
    end else if (pipe_occ_q[2]) begin
      dlv_idx = 2'd2;
      dlv_matured = (32'(pipe_age_q[2]) + 32'd1) >=
                    (pipe_dep_q[2] ? 32'd3 : 32'd2);
    end else if (pipe_occ_q[1]) begin
      dlv_idx = 2'd1;
      dlv_matured = (32'(pipe_age_q[1]) + 32'd1) >=
                    (pipe_dep_q[1] ? 32'd3 : 32'd2);
    end
  end

  always_comb begin
    ctx_is_pipe = 1'b0;
    ctx_instr = I_q;
    if (pl_starting_c && dlv_matured && pipe_occ_q[dlv_idx] &&
        !pipe_nt_q[dlv_idx]) begin
      ctx_is_pipe = 1'b1;
      ctx_instr = pipe_instr_q[dlv_idx];
    end else if (ft_complete_c) begin
      ctx_instr = op_instr_q;
    end else if (pl_starting_c) begin
      ctx_instr = pend_instr(status_q, I_q, IT_q);
    end
  end

  // delivery-time operand registers: a pipeline start commits the temp
  // and direct writes before delivering the matured entry, so the
  // delivered op computes on the committed values (the oracle commits
  // temps at pipeline_start, before entry_delivery). Computed from
  // pre-ALU signals only (accept/acc_opt_c come from the pure-control
  // block) so the operand mux stays off the ALU-result cone.
  logic [63:0] dR, dS;
  logic rva_c, sva_c;
  logic [63:0] rt_c, st_c;
  always_comb begin
    dR = R_q;
    dS = S_q;
    rva_c = status_q[7];
    sva_c = status_q[8];
    rt_c = RT_q;
    st_c = ST_q;
    if (accept_c) begin
      case (acc_opt_c)
        3'b000: begin
          rt_c = {r_i, s_i};
          rva_c = 1'b1;
        end
        3'b001: begin
          st_c = {r_i, s_i};
          sva_c = 1'b1;
        end
        3'b010: begin
          rt_c = {r_i, r_i};
          st_c = {s_i, s_i};
          rva_c = 1'b1;
          sva_c = 1'b1;
        end
        3'b011: begin
          rva_c = r_i[7];
          sva_c = r_i[8];
        end
        3'b111: begin
          rva_c = 1'b0;
          sva_c = 1'b0;
        end
        default: ;
      endcase
    end
    if (rva_c) dR = rt_c;
    if (sva_c) dS = st_c;
    // a held direct-write pending commits only at a pipeline start
    // (flow-through starts never commit it, matching the oracle where
    // start_operation leaves pending_direct_* untouched)
    if (mode_pl(mode_q) && pdr_v && !(accept_c && acc_opt_c == 3'b111))
      dR = pdr_q;
    if (mode_pl(mode_q) && pds_v && !(accept_c && acc_opt_c == 3'b111))
      dS = pds_q;
    if (accept_c && acc_opt_c == 3'b000 && dreqt0_i) dR = {r_i, s_i};
    if (accept_c && acc_opt_c == 3'b001 && dreqt0_i) dS = {r_i, s_i};
  end

  function automatic logic [63:0] op_mux_w2(input logic [3:0] sel,
                                            input logic is_int,
                                            input logic [1:0] fam,
                                            input logic [63:0] r,
                                            input logic [63:0] s);
    if (sel == 4'b0000) return r;
    if (sel == 4'b0001) return s;
    if (sel[3]) return RF_q[3'(sel[2:0])];
    if (is_int) return int_const_word(sel);
    return fp_const_word(fam, sel);
  endfunction

  modealu_t mf_tmp;  // mode_fields through a variable: a function-call
                     // field select lowers to a Yosys-illegal part-select
  always_comb begin
    // the on-chip FP constants are supplied as double-precision numbers
    // in the format selected by PFF (Table 8), so the constant-family
    // code is the PFF field itself (0 IEEE, 1 DEC D, 2 DEC G, 3 IBM);
    // integer operations use the integer constant store via op_mux_w2's
    // is_int select
    mf_tmp = mode_fields(mode_q);
    ctx_fam = mf_tmp.pff;
    // Q of Scale T to Floating-Point by Q (integer CO 00111) is a
    // floating-point operand: it reads the FP constant store
    q_is_int = i_ifi(ctx_instr) && (i_co(ctx_instr) != 5'b00111);
    alu_pw = op_mux_w2(i_pms(ctx_instr), i_ifi(ctx_instr), ctx_fam,
                       ctx_is_pipe ? dR : R_q, ctx_is_pipe ? dS : S_q);
    alu_qw = op_mux_w2(i_qms(ctx_instr), q_is_int, ctx_fam,
                       ctx_is_pipe ? dR : R_q, ctx_is_pipe ? dS : S_q);
    alu_pp = op_mux_p(i_pms(ctx_instr), i_ipr(ctx_instr));
    alu_qp = op_mux_p(i_qms(ctx_instr), i_ipr(ctx_instr));
    if (ctx_is_pipe && pipe_mac_q[dlv_idx]) begin
      // the MAC's T operand captured from the following instruction
      alu_tw = pipe_tword_q[dlv_idx];
      alu_tp = pipe_tprec_q[dlv_idx];
    end else begin
      alu_tw = op_mux_w2(i_tms(ctx_instr), i_ifi(ctx_instr), ctx_fam,
                         ctx_is_pipe ? dR : R_q, ctx_is_pipe ? dS : S_q);
      alu_tp = op_mux_p(i_tms(ctx_instr), i_ipr(ctx_instr));
    end
    alu_tov_v = ctx_is_pipe && pipe_mac_q[dlv_idx];
    alu_tov_w = pipe_tword_q[dlv_idx];
    alu_tov_p = pipe_tprec_q[dlv_idx];
    alu_instr.co     = i_co(ctx_instr);
    alu_instr.if_int = i_ifi(ctx_instr);
    alu_instr.sip    = i_sip(ctx_instr);
    alu_instr.siq    = i_siq(ctx_instr);
    alu_instr.sit    = i_sit(ctx_instr);
    alu_instr.sif    = i_sif(ctx_instr);
    alu_instr.ipr    = i_ipr(ctx_instr);
    alu_instr.rpr    = i_rpr(ctx_instr);
    alu_instr.pms    = i_pms(ctx_instr);
    alu_instr.qms    = i_qms(ctx_instr);
    alu_instr.tms    = i_tms(ctx_instr);
    alu_instr.rf     = i_rf(ctx_instr);
    alu_instr.rfs    = i_rfs(ctx_instr);
    alu_mode = mode_fields(mode_q);
  end

  amd_am29027_alu u_alu (
      .instr (alu_instr),
      .mode_i (alu_mode),
      .pw (alu_pw),
      .qw (alu_qw),
      .tw (alu_tw),
      .pp (alu_pp),
      .qp (alu_qp),
      .tp (alu_tp),
      .t_ov_valid (alu_tov_v),
      .t_ov_word (alu_tov_w),
      .t_ov_prec (alu_tov_p),
      .res (alu_res)
  );

  // read F-bus word selection — reads the NEXT-state variables so a
  // response presents the post-completion register state (the oracle
  // completes operations before handling reads). The n* variables are
  // assigned before the read block in the main always_comb.
  function automatic logic [31:0] f_bus_word(input logic [2:0] opt,
                                             input logic [4:0] sidx);
    if (opt == 3'b000) return nFreg[63:32];
    if (opt == 3'b001) return nFreg[31:0];
    if (opt == 3'b010) return {25'b0, nFlags};
    if (opt == 3'b011) return {21'b0, nstatus};
    return save_word_val_n(sidx);
  endfunction

  function automatic logic [31:0] save_word_val_n(input logic [4:0] idx);
    case (idx)
      5'd0: return nI;
      5'd1: return nIT;
      5'd2: return nR[31:0];
      5'd3: return nR[63:32];
      5'd4: return nS[31:0];
      5'd5: return nS[63:32];
      5'd6: return nRT[31:0];
      5'd7: return nRT[63:32];
      5'd8: return nST[31:0];
      5'd9: return nST[63:32];
      5'd10: return {21'b0, nstatus};
      5'd11: return nPrec;
      5'd12: return nRF[0][31:0];
      5'd13: return nRF[0][63:32];
      5'd14: return nRF[1][31:0];
      5'd15: return nRF[1][63:32];
      5'd16: return nRF[2][31:0];
      5'd17: return nRF[2][63:32];
      5'd18: return nRF[3][31:0];
      5'd19: return nRF[3][63:32];
      5'd20: return nRF[4][31:0];
      5'd21: return nRF[4][63:32];
      5'd22: return nRF[5][31:0];
      5'd23: return nRF[5][63:32];
      5'd24: return nRF[6][31:0];
      5'd25: return nRF[6][63:32];
      5'd26: return nRF[7][31:0];
      5'd27: return nRF[7][63:32];
      5'd28: return nMode[31:0];
      5'd29: return nMode[63:32];
      default: return 32'b0;
    endcase
  endfunction

  // ------------------------------------------------------------ next state
  logic [63:0] w64;
  logic valid_req;
  logic accept;
  logic start_now;
  logic [2:0] acc_opt;
  logic nx_cda, nx_drdy, nx_derr, nx_excp, nx_foe;
  logic [31:0] nx_f;
  logic pl_before;
  logic pl_inv;
  logic ws_retime;       // write-status dreqt0 retime at this edge
  logic [5:0] st_exc;
  logic st_es;
  logic rd_hold;
  logic do_pl_start;     // start event in pipeline mode
  logic do_ft_start;     // start event in flow-through mode
  logic pl_advance;      // pipeline aging + delivery + insert
  logic pipe_insert;
  logic [31:0] start_instr;
  logic dlv_fire;        // deliver the matured entry now
  logic dlv_pop;         // the matured entry leaves the pipe (valid or not)
  logic [63:0] nR, nS, nRT, nST;
  logic [31:0] nI, nIT;
  logic [10:0] nstatus;
  logic nOpActive;
  logic [3:0] nOpCycles;
  logic [31:0] nOpInstr;
  logic [63:0] nFreg;
  logic [6:0] nFlags;
  logic [31:0] nPrec;
  logic [7:0][63:0] nRF;
  logic nRfWe;
  logic [2:0] nRfAddr;
  logic nHalted, nDummy, nSaveActive;
  logic [4:0] nSaveIdx;
  logic nLsbArmed, nReadOutV, nLastValid, nLastRw;
  logic [2:0] nReadOutOpt, nLastOpt;
  logic nPdrV, nPdsV, nPdiV;
  logic [63:0] nPdr, nPds;
  logic [31:0] nPdi;
  logic [63:0] nMode;

  always_comb begin
    // defaults
    valid_req = valid_req_c;
    accept = accept_c;
    acc_opt = acc_opt_c;
    start_now = start_direct_c || start_pend_c;
    nx_cda = 1'b0;
    nx_drdy = 1'b1;
    nx_derr = 1'b1;
    nx_excp = (status_q[6] && mode_ex(mode_q)) ? 1'b0 : 1'b1;
    nx_f = 32'b0;
    nx_foe = 1'b0;
    pl_before = mode_pl(mode_q);
    pl_inv = 1'b0;
    ws_retime = 1'b0;
    st_exc = 6'b0; st_es = 1'b0; rd_hold = 1'b0;
    do_pl_start = 1'b0;
    do_ft_start = 1'b0;
    pl_advance = 1'b0;
    pipe_insert = 1'b0;
    start_instr = pend_instr(status_q, I_q, IT_q);
    dlv_fire = 1'b0;
    dlv_pop = 1'b0;
    nR = R_q; nS = S_q; nI = I_q; nRT = RT_q; nST = ST_q; nIT = IT_q;
    nstatus = status_q;
    nOpActive = op_active_q;
    nOpCycles = op_cycles_q;
    nOpInstr = op_instr_q;
    nFreg = Freg_q;
    nFlags = flags_q;
    nPrec = prec_q;
    nRfWe = 1'b0;
    nRfAddr = 3'b0;
    nHalted = halted_q;
    nDummy = dummy_q;
    nSaveActive = save_active_q;
    nSaveIdx = save_idx_q;
    nLsbArmed = lsb_armed_q;
    nReadOutV = read_out_valid_q;
    nLastValid = valid_req;
    nLastRw = rw_i;
    nLastOpt = opt_i;
    nReadOutOpt = read_out_opt_q;
    nPdrV = pdr_v; nPdsV = pds_v; nPdiV = pdi_v;
    nPdr = pdr_q; nPds = pds_q; nPdi = pdi_q;
    nMode = mode_q;
    for (int j = 0; j < 8; j = j + 1) nRF[j] = RF_q[j];

    // pipeline mode: op_active covers only the stage-1 traversal and
    // clears at the next timer pass, before any request handling
    if (op_active_q && mode_pl(mode_q)) begin
      nOpActive = 1'b0;
      nOpCycles = 4'b0;
    end

    // ---- pending op start (previous op just finished / idle). The
    // oracle evaluates this gate before the write handling, so a
    // same-cycle accepted write must not leak into the started
    // instruction or the temp transfers; the n-registers still hold
    // the registered pre-write state here.
    if (!nOpActive && nstatus[10] && !halted_q && spec_complete(status_q, I_q, IT_q)) begin
      if (nstatus[9]) begin nI = IT_q; nstatus[9] = 1'b0; end
      if (nstatus[7]) begin nR = RT_q; nstatus[7] = 1'b0; end
      if (nstatus[8]) begin nS = ST_q; nstatus[8] = 1'b0; end
      nstatus[10] = 1'b0;
      nOpActive = 1'b1;
      nOpInstr = nI;
      nDummy = 1'b0;
      start_instr = nI;
      if (mode_pl(mode_q)) begin
        do_pl_start = 1'b1;
        nOpCycles = mode_pltc(mode_q);
        // pipeline_start drops the held direct-write pendings
        nPdrV = 1'b0; nPdsV = 1'b0; nPdiV = 1'b0;
      end else begin
        do_ft_start = 1'b1;
        nOpCycles = timer_for(nI, mode_q);
      end
    end

    // ---- CDA next state
    if (halted_q) nx_cda = 1'b1;
    else if (nOpActive && spec_complete(status_q, I_q, IT_q) && !do_pl_start && !do_ft_start &&
             !ft_complete_c)
      nx_cda = 1'b1;
    else nx_cda = 1'b0;

    // ---- write acceptance / halted DERR
    if (valid_req && !rw_i) begin
      if (halted_q) begin
        if (!last_valid_q || last_opt_q != opt_i || last_rw_q != rw_i)
          nx_derr = 1'b0;
      end else if (cda_q == 1'b0) begin
        accept = 1'b1;
        acc_opt = opt_i;
      end
    end

    // ---- apply accepted write
    if (accept) begin
      case (acc_opt)
        3'b000: begin  // Write Operand R (MSB half on R, LSB on S)
          nRT = {r_i, s_i};
          nstatus[7] = 1'b1;
          if (dreqt0_i) begin
            nPdrV = 1'b1;
            nPdr = {r_i, s_i};
            if (nOpActive && !ft_complete_c) begin
              nstatus[10] = 1'b1;
              start_now = 1'b0;
            end else begin
              start_now = 1'b1;
            end
          end
        end
        3'b001: begin  // Write Operand S
          nST = {r_i, s_i};
          nstatus[8] = 1'b1;
          if (dreqt0_i) begin
            nPdsV = 1'b1;
            nPds = {r_i, s_i};
            if (nOpActive && !ft_complete_c) begin
              nstatus[10] = 1'b1;
              start_now = 1'b0;
            end else begin
              start_now = 1'b1;
            end
          end
        end
        3'b010: begin  // Write Operands R, S (each word to both halves)
          nRT = {r_i, r_i};
          nST = {s_i, s_i};
          nstatus[7] = 1'b1;
          nstatus[8] = 1'b1;
          if (dreqt0_i) begin
            nPdrV = 1'b1;
            nPdr = {r_i, r_i};
            nPdsV = 1'b1;
            nPds = {s_i, s_i};
            if (nOpActive && !ft_complete_c) begin
              nstatus[10] = 1'b1;
              start_now = 1'b0;
            end else begin
              start_now = 1'b1;
            end
          end
        end
        3'b011: begin  // Write Mode (LSB on R, MSB on S)
          nMode = {s_i, r_i};
          if (mode_pl({s_i, r_i}) && !pl_before) pl_inv = 1'b1;
        end
        3'b100: begin  // Write Status
          nstatus = r_i[10:0];
          if (dreqt0_i) begin
            if (mode_pl(mode_q)) begin
              pl_inv = 1'b1;
            end else begin
              nOpActive = 1'b1;
              nOpCycles = timer_for(I_q, mode_q);
              nOpInstr = I_q;
              nDummy = 1'b1;
              ws_retime = 1'b1;
            end
          end
        end
        3'b101: begin  // Write RF Precisions
          nPrec = {prec_q[31:8], r_i[7:0]};
        end
        3'b110: begin  // Write Instruction (from bus I)
          nIT = i_i;
          nstatus[9] = 1'b1;
          if (dreqt0_i) begin
            nPdiV = 1'b1;
            nPdi = i_i;
            if (nOpActive && !ft_complete_c) begin
              nstatus[10] = 1'b1;
              start_now = 1'b0;
            end else begin
              start_now = 1'b1;
            end
          end
        end
        3'b111: begin  // Advance Temp Registers
          if (nstatus[9]) begin nI = IT_q; nstatus[9] = 1'b0; end
          if (nstatus[7]) begin nR = RT_q; nstatus[7] = 1'b0; end
          if (nstatus[8]) begin nS = ST_q; nstatus[8] = 1'b0; end
          nstatus[10] = 1'b0;
        end
        default: ;
      endcase
    end

    // ---- DREQT0 start (no op in progress next cycle)
    if (start_now) begin
      // temps transfer for valid temps — the oracle's write handler
      // updates the temp registers before pipeline_start commits them,
      // so the transfer picks up same-cycle writes (n-versions)
      if (nstatus[9]) begin nI = nIT; nstatus[9] = 1'b0; end
      if (nstatus[7]) begin nR = nRT; nstatus[7] = 1'b0; end
      if (nstatus[8]) begin nS = nST; nstatus[8] = 1'b0; end
      nstatus[10] = 1'b0;
      // direct write of the accompanying datum: the oracle commits
      // exactly the port whose dt0 write triggered this start, taking
      // the same-cycle value (a held pending was overwritten by it)
      if (accept && dreqt0_i && acc_opt == 3'b000) begin
        nR = nPdr;
      end
      if (accept && dreqt0_i && acc_opt == 3'b001) begin
        nS = nPds;
      end
      if (accept && dreqt0_i && acc_opt == 3'b110) begin
        nI = nPdi;
      end
      nOpActive = 1'b1;
      nOpInstr = nI;
      nDummy = 1'b0;
      start_instr = nI;
      if (mode_pl(mode_q)) begin
        do_pl_start = 1'b1;
        nOpCycles = mode_pltc(mode_q);
        // pipeline_start drops the held direct-write pendings
        nPdrV = 1'b0; nPdsV = 1'b0; nPdiV = 1'b0;
      end else begin
        do_ft_start = 1'b1;
        nOpCycles = timer_for(nI, mode_q);
      end
    end

    // ---- pipeline start event: advance + deliver + insert
    if (do_pl_start) begin
      pl_advance = 1'b1;
      pipe_insert = 1'b1;
      // the oracle's entry_delivery pops the deepest entry as soon as
      // its aged stage reaches depth+1 — maturity, not slot depth. An
      // invalidated entry still occupies its list position and consumes
      // that start's delivery slot; it just produces no update
      if (dlv_matured && pipe_occ_q[dlv_idx]) begin
        dlv_pop = 1'b1;
        if (pipe_valid_q[dlv_idx]) dlv_fire = 1'b1;
      end
    end

    // ---- delivery writeback (pipeline) / completion writeback (FT)
    if (dlv_fire) begin
      nFreg = alu_res.word;
      nFlags = alu_res.flags;
      if (i_rf(ctx_instr) && !(mode_he(mode_q) && status_q[6])) begin
        nRF[3'(i_rfs(ctx_instr))] = alu_res.word;
        nPrec[{2'b00, i_rfs(ctx_instr)}] = i_rpr(ctx_instr);
      end
      // status update
      st_exc = alu_res.exc;
      if (st_exc[0]) nstatus[0] = 1'b1;
      if (st_exc[1]) nstatus[1] = 1'b1;
      if (st_exc[2]) nstatus[2] = 1'b1;
      if (st_exc[3]) nstatus[3] = 1'b1;
      if (st_exc[4]) nstatus[4] = 1'b1;
      if (st_exc[5]) nstatus[5] = 1'b1;
      st_es = 1'b0;
      if (nstatus[0] && !nMode[22]) st_es = 1'b1;
      if (nstatus[1] && !nMode[23]) st_es = 1'b1;
      if (nstatus[2] && !nMode[24]) st_es = 1'b1;
      if (nstatus[3] && !nMode[25]) st_es = 1'b1;
      if (nstatus[4] && !nMode[26]) st_es = 1'b1;
      if (nstatus[5] && !nMode[27]) st_es = 1'b1;
      if (st_es) nstatus[6] = 1'b1;
      if (mode_he(nMode) && st_es) nHalted = 1'b1;
    end
    if (ft_complete_c) begin
      // flow-through completion (timer expiry at this edge): the oracle
      // completes the operation before any same-cycle start, so the
      // writeback always happens
      nFreg = alu_res.word;
      nFlags = alu_res.flags;
      if (!nDummy) begin
        if (i_rf(op_instr_q) && !(mode_he(mode_q) && status_q[6])) begin
          nRF[3'(i_rfs(op_instr_q))] = alu_res.word;
          nPrec[{2'b00, i_rfs(op_instr_q)}] = i_rpr(op_instr_q);
        end
        st_exc = alu_res.exc;
        if (st_exc[0]) nstatus[0] = 1'b1;
        if (st_exc[1]) nstatus[1] = 1'b1;
        if (st_exc[2]) nstatus[2] = 1'b1;
        if (st_exc[3]) nstatus[3] = 1'b1;
        if (st_exc[4]) nstatus[4] = 1'b1;
        if (st_exc[5]) nstatus[5] = 1'b1;
        st_es = 1'b0;
        if (nstatus[0] && !nMode[22]) st_es = 1'b1;
        if (nstatus[1] && !nMode[23]) st_es = 1'b1;
        if (nstatus[2] && !nMode[24]) st_es = 1'b1;
        if (nstatus[3] && !nMode[25]) st_es = 1'b1;
        if (nstatus[4] && !nMode[26]) st_es = 1'b1;
        if (nstatus[5] && !nMode[27]) st_es = 1'b1;
        if (st_es) nstatus[6] = 1'b1;
        if (mode_he(nMode) && st_es) nHalted = 1'b1;
      end
      if (!do_pl_start && !do_ft_start) begin
        if (!ws_retime) begin
          nOpActive = 1'b0;
          nOpCycles = 4'b0;
          nDummy = 1'b0;
          // a pending op starts immediately after completion
          if (nstatus[10] && !nHalted && spec_complete(status_q, I_q, IT_q)) begin
            if (nstatus[9]) begin nI = IT_q; nstatus[9] = 1'b0; end
            if (nstatus[7]) begin nR = RT_q; nstatus[7] = 1'b0; end
            if (nstatus[8]) begin nS = ST_q; nstatus[8] = 1'b0; end
            nstatus[10] = 1'b0;
            nOpActive = 1'b1;
            nOpInstr = pend_instr(status_q, I_q, IT_q);
            nOpCycles = timer_for(nOpInstr, mode_q);
          end
        end else begin
          // a same-edge write-status retime runs after the completion
          // and after any pending start: the oracle commits the pending
          // spec's temp transfers into the working registers (they
          // survive the status overwrite) and the retime then replaces
          // the running op with the transferred instruction register
          if (status_q[10] && !nHalted && spec_complete(status_q, I_q, IT_q)) begin
            if (status_q[9]) nI = IT_q;
            if (status_q[7]) nR = RT_q;
            if (status_q[8]) nS = ST_q;
            nOpInstr = nI;
            nOpCycles = timer_for(nI, mode_q);
          end
        end
      end
    end

    // ---- read handling
    if (valid_req && rw_i && opt_i <= 3'b100) begin
      nReadOutV = 1'b1;
      nReadOutOpt = opt_i;
    end else begin
      // a write request or a released request drops the outstanding
      // read response (the oracle answers only while the read request
      // is held)
      nReadOutV = 1'b0;
    end
    if (nReadOutV) begin
      // hold decision on the post-completion op state (the oracle
      // completes operations before handling reads). Pipeline mode: the
      // pending start consumed OPP earlier in this edge, so the hold
      // test sees the post-start status (the oracle's read handling
      // runs after its pending start too). Flow-through: the op state
      // after the completion/start blocks.
      rd_hold = mode_pl(mode_q)
                    ? status_q[10] && nstatus[10] && spec_complete(status_q, I_q, IT_q)
                    : (nOpActive || spec_complete(status_q, I_q, IT_q));
      if (!rd_hold) begin
        nx_f = f_bus_word(nReadOutOpt, nSaveIdx);
        nx_foe = 1'b1;
        nx_drdy = 1'b0;
        // DERR on a held read reports an UNMASKED exception status:
        // recomputed from the sticky bits vs the mode masks, not the
        // latched ES bit (a Write Status can clear ES while sticky
        // unmasked bits remain)
        if (!dreqt0_i && unmasked_es_f(nstatus, nMode)) nx_derr = 1'b0;
        nLsbArmed = (nReadOutOpt == 3'b001);
        if (nReadOutOpt == 3'b100) begin
          // the first response presents word 0 (idx is reset by the
          // restart block) and every response advances the pointer
          nSaveActive = 1'b1;
          if (nSaveIdx != 5'd29) nSaveIdx = nSaveIdx + 5'd1;
        end else begin
          nReadOutV = 1'b0;
        end
      end
    end
    // save sequence restarts after any non-save request
    if (!(valid_req && rw_i && opt_i == 3'b100)) begin
      if (!valid_req || last_valid_q != valid_req || last_opt_q != opt_i ||
          last_rw_q != rw_i) begin
        if (nSaveActive && !(valid_req && rw_i && opt_i == 3'b100)) begin
          nSaveActive = 1'b0;
          nSaveIdx = 5'd0;
        end
      end
    end

    // ---- pipeline aging/insert (registered writeback signals)
    if (pl_advance) begin
      // deliver consumed the deepest slot; age the rest and insert
    end
  end


  // ------------------------------------------------------------ pipe next state
  logic [3:0][31:0] nPipeInstr;
  logic [3:0]       nPipeValid;
  logic [3:0]       nPipeOcc;
  logic [3:0]       nPipeMac;
  logic [3:0]       nPipeNt;
  logic [3:0][1:0]  nPipeAge;
  logic [3:0]       nPipeDep;
  logic [3:0][63:0] nPipeTword;
  logic [3:0]       nPipeTprec;
  logic [3:0]  tms_next;      // the starting instruction's T mux
  logic        ipr_next;
  logic [63:0] tword_next;
  logic        tprec_next;

  always_comb begin
    for (int j = 0; j < 4; j = j + 1) begin
      nPipeInstr[j] = pipe_instr_q[j];
      nPipeValid[j] = pipe_valid_q[j];
      nPipeOcc[j] = pipe_occ_q[j];
      nPipeMac[j] = pipe_mac_q[j];
      nPipeNt[j] = pipe_nt_q[j];
      nPipeAge[j] = pipe_age_q[j];
      nPipeDep[j] = pipe_dep_q[j];
      nPipeTword[j] = pipe_tword_q[j];
      nPipeTprec[j] = pipe_tprec_q[j];
    end
    tms_next = i_tms(start_instr);
    ipr_next = i_ipr(start_instr);
    // the MAC T capture reads the post-commit registers (the oracle
    // resolves T after the temps/direct commit in pipeline_start)
    tword_next = op_mux_w2(tms_next, i_ifi(start_instr), ctx_fam, dR, dS);
    tprec_next = op_mux_p(tms_next, ipr_next);
    // invalidation keeps the entries in the pipe (they still age and
    // consume their delivery slot); only the result update is dropped
    if (pl_inv) begin
      for (int j = 0; j < 4; j = j + 1) nPipeValid[j] = 1'b0;
    end
    if (pl_advance) begin
      // age every entry toward the deeper slots
      for (int j = 3; j > 0; j = j - 1) begin
        nPipeInstr[j] = pipe_instr_q[j-1];
        nPipeValid[j] = pipe_valid_q[j-1];
        nPipeOcc[j] = pipe_occ_q[j-1];
        nPipeMac[j] = pipe_mac_q[j-1];
        nPipeNt[j] = pipe_nt_q[j-1];
        nPipeAge[j] = pipe_age_q[j-1] + 2'd1;
        nPipeDep[j] = pipe_dep_q[j-1];
        nPipeTword[j] = pipe_tword_q[j-1];
        nPipeTprec[j] = pipe_tprec_q[j-1];
      end
      // the popped entry leaves the list: its shifted copy is vacated so
      // it neither delivers again nor blocks a younger entry
      if (dlv_pop && dlv_idx != 2'd3) begin
        nPipeOcc[dlv_idx + 1] = 1'b0;
        nPipeNt[dlv_idx + 1] = 1'b0;
      end
      // resolve T for the entry that still needs it — the newest such
      // entry first, as the reference model scans its list (the T source
      // is the instruction starting now)
      for (int j = 1; j < 4; j = j + 1) begin
        if (nPipeOcc[j] && nPipeNt[j]) begin
          nPipeNt[j] = 1'b0;
          nPipeTword[j] = tword_next;
          nPipeTprec[j] = tprec_next;
          break;
        end
      end
      // the new entry enters stage 1 at slot 0
      nPipeInstr[0] = start_instr;
      nPipeValid[0] = 1'b1;
      nPipeOcc[0] = 1'b1;
      nPipeMac[0] = (i_co(start_instr) == 5'b01000);
      nPipeNt[0] = (i_co(start_instr) == 5'b01000);
      nPipeAge[0] = 2'd0;
      nPipeDep[0] = (i_co(start_instr) == 5'b01000);
      nPipeTword[0] = 64'b0;
      nPipeTprec[0] = 1'b0;
    end
  end

  // ------------------------------------------------------------ clock
  always_ff @(posedge clk_i or negedge reset_n_i) begin
    if (!reset_n_i) begin
      status_q <= 11'b0;
      flags_q  <= 7'b0;
      op_active_q <= 1'b0;
      op_cycles_q <= 4'b0;
      op_instr_q <= 32'b0;
      dummy_q <= 1'b0;
      halted_q <= 1'b0;
      save_active_q <= 1'b0;
      save_idx_q <= 5'b0;
      lsb_armed_q <= 1'b0;
      read_out_valid_q <= 1'b0;
      read_out_opt_q <= 3'b0;
      last_valid_q <= 1'b0;
      last_rw_q <= 1'b0;
      last_opt_q <= 3'b0;
      pdr_v <= 1'b0; pds_v <= 1'b0; pdi_v <= 1'b0;
      pdr_q <= 64'b0; pds_q <= 64'b0; pdi_q <= 32'b0;
      cda_q <= 1'b0;   // CDA active during/after reset
      drdy_q <= 1'b1;
      derr_q <= 1'b1;
      excp_q <= 1'b1;
      f_oe_q <= 1'b0;
      fbus_q <= 32'b0;
      Freg_q <= 64'b0;
      prec_q <= 32'h0100_0000;   // ARL identification in bits 31-24
      for (int j = 0; j < 4; j = j + 1) begin
        pipe_valid_q[j] <= 1'b0;
        pipe_occ_q[j] <= 1'b0;
        pipe_mac_q[j] <= 1'b0;
        pipe_nt_q[j] <= 1'b0;
        pipe_age_q[j] <= 2'b0;
        pipe_dep_q[j] <= 1'b0;
        pipe_instr_q[j] <= 32'b0;
        pipe_tword_q[j] <= 64'b0;
        pipe_tprec_q[j] <= 1'b0;
      end
      // operand/instruction/mode registers are NOT initialized
      // (datasheet reset section + spec assumption ledger)
    end else begin
      R_q <= nR;
      S_q <= nS;
      I_q <= nI;
      RT_q <= nRT;
      ST_q <= nST;
      IT_q <= nIT;
      status_q <= nstatus;
      op_active_q <= nOpActive;
      op_cycles_q <= nOpCycles;
      op_instr_q <= nOpInstr;
      Freg_q <= nFreg;
      flags_q <= nFlags;
      prec_q <= nPrec;
      halted_q <= nHalted;
      dummy_q <= nDummy;
      save_active_q <= nSaveActive;
      save_idx_q <= nSaveIdx;
      lsb_armed_q <= nLsbArmed;
      read_out_valid_q <= nReadOutV;
      read_out_opt_q <= nReadOutOpt;
      last_valid_q <= nLastValid;
      last_rw_q <= nLastRw;
      last_opt_q <= nLastOpt;
      pdr_v <= nPdrV; pds_v <= nPdsV; pdi_v <= nPdiV;
      pdr_q <= nPdr; pds_q <= nPds; pdi_q <= nPdi;
      mode_q <= nMode;
      for (int j = 0; j < 8; j = j + 1) RF_q[j] <= nRF[j];
      for (int j = 0; j < 4; j = j + 1) begin
        pipe_instr_q[j] <= nPipeInstr[j];
        pipe_valid_q[j] <= nPipeValid[j];
        pipe_occ_q[j] <= nPipeOcc[j];
        pipe_mac_q[j] <= nPipeMac[j];
        pipe_nt_q[j] <= nPipeNt[j];
        pipe_age_q[j] <= nPipeAge[j];
        pipe_dep_q[j] <= nPipeDep[j];
        pipe_tword_q[j] <= nPipeTword[j];
        pipe_tprec_q[j] <= nPipeTprec[j];
      end
      cda_q <= nx_cda;
      drdy_q <= nx_drdy;
      derr_q <= nx_derr;
      excp_q <= nx_excp;
      f_oe_q <= nx_foe;
      fbus_q <= nx_f;
    end
  end

  // output pads (three-state pad-split convention)
  assign cda_o = cda_q;
  assign cda_oe_o = ~slave_i && !oe_i;
  assign drdy_o = drdy_q;
  assign drdy_oe_o = ~slave_i && !oe_i;
  assign derr_o = derr_q;
  assign derr_oe_o = ~slave_i && !oe_i;
  assign excp_o = excp_q;
  assign excp_oe_o = ~slave_i && !oe_i;
  assign mserr_o = 1'b0;
  assign f_o = fbus_q;
  assign f_oe_o = f_oe_q && ~slave_i && !oe_i;

`ifdef FORMAL
  logic [63:0] o_R, o_S, o_RT, o_ST, o_F;
  logic [31:0] o_I, o_IT, o_mode, o_prec;
  logic [10:0] o_status;
  logic [6:0] o_flags;
  logic o_op_active, o_halted, o_save_active, o_read_valid;
  logic [4:0] o_save_idx;
  logic [2:0] o_read_opt;
  logic [3:0] o_op_cycles;
  logic [31:0] o_op_instr;
  always_comb begin
    o_R = R_q; o_S = S_q; o_RT = RT_q; o_ST = ST_q; o_F = Freg_q;
    o_I = I_q; o_IT = IT_q; o_mode = mode_q[31:0]; o_prec = prec_q;
    o_status = status_q; o_flags = flags_q;
    o_op_active = op_active_q; o_halted = halted_q;
    o_save_active = save_active_q; o_save_idx = save_idx_q;
    o_read_valid = read_out_valid_q; o_read_opt = read_out_opt_q;
    o_op_cycles = op_cycles_q; o_op_instr = op_instr_q;
  end
  `ifndef A27SIM
  `include "amd_am29027_props.sv"
  `endif
`endif

endmodule
/* verilator lint_on UNUSED */
