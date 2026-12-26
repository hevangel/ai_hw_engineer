// Instruction-level proof of the PDP-1: the real microcode, Am2910 and five
// Am2901 slices against the instruction definitions.
//
// From reset the machine runs lac 3, lio 4 and then one arbitrary
// instruction. AC, IO, the operand, the indirect word, the test word and the
// sense switches are arbitrary. At the next instruction start AC, IO, OV, PC,
// the program flags and the one memory write must equal the values computed
// here from the 1961 handbook's rules as SIMH pdp1_cpu.c states them.
//
// Outside the proof: xct, iot, more than one indirect step, extend mode,
// sequence breaks, and OV or program flags set before the instruction.
module pdp1_isa_props;
  localparam logic [17:0] ONES = 18'o777777;

  logic clk = 1'b0;
  logic [2:0] rst_cnt = 3'd0;
  always_ff @($global_clock) clk <= !clk;
  always_ff @(posedge clk) if (!rst_cnt[2]) rst_cnt <= rst_cnt + 3'd1;
  wire rst_n = rst_cnt[1] | rst_cnt[2];

  (* anyconst *) logic [17:0] insn, ac0, io0, w1, w2, tw;
  (* anyconst *) logic [5:0]  ss;
  (* anyseq *)   logic [17:0] other;

  // ------------------------------------------------------------ machine
  logic [15:0] ma, t_pc;
  logic [17:0] t_ac, t_io, host_r, rdata;
  logic [19:0] y;
  logic [5:0]  t_pf;
  logic        t, t_ov, halted, illegal;
  wire         we = host_r[0];
  pdp1_am29xx dut (
      .clk_i(clk), .rst_n_i(rst_n), .tw_i(tw), .ss_i(ss), .resume_i(1'b0),
      .stop_i(1'b0), .key_stb_i(1'b0), .key_i(2'd0), .key_up_i(1'b0), .ta_i(16'd0), .ext_sw_i(1'b0),
      .tape_valid_i(1'b0), .tape_data_i(18'd0), .kbd_valid_i(1'b0), .kbd_data_i(18'd0),
      .sbs_req_i(1'b0), .sbs16_i(1'b0), .drp_sel_i(1'b0), .tick_i(1'b0), .ctl_i(18'd0),
      .pen_en_i(1'b0), .pen_x_i(10'd0), .pen_y_i(10'd0),
      .dt_mrdata_i(18'd0), .drm_mrdata_i(18'd0), .mem_banks_i(5'd1),
      .ma_o(ma), .dbg_y_o(y), .halted_o(halted), .illegal_o(illegal),
      .trace_o(t), .trace_pc_o(t_pc), .trace_ac_o(t_ac), .trace_io_o(t_io),
      .trace_ov_o(t_ov), .trace_pf_o(t_pf),
      .host_addr_i(16'd0), .host_wdata_i(rdata), .host_we_i(1'b0), .host_rdata_o(host_r));

  // ------------------------------------------------------------- memory
  wire [11:0] y1 = insn[11:0];
  function automatic logic [17:0] m1(input logic [15:0] a, input logic [17:0] dflt);
    if (a == 16'd0)           m1 = 18'o200003;    // lac 3
    else if (a == 16'd1)      m1 = 18'o220004;    // lio 4
    else if (a == 16'd2)      m1 = insn;
    else if (a == 16'd3)      m1 = ac0;
    else if (a == 16'd4)      m1 = io0;
    else if (a == {4'd0, y1}) m1 = w1;
    else                      m1 = dflt;
  endfunction
  // The word at the instruction's address; if it is an indirect word, w2 is
  // at the address it holds (unless that word is one of the above).
  wire [17:0] ptr = m1({4'd0, y1}, 18'd0);
  assign rdata = m1(ma, (ma == {4'd0, ptr[11:0]}) ? w2 : other);

  // ------------------------------------------------------ specification
  wire [4:0]  op  = insn[17:13];
  wire        i5  = insn[12];
  // and-xor, lac-dzm, add-dis, jmp, jsp: the opcodes with an indirect bit
  wire        memref = (op >= 5'o01 && op <= 5'o03) || (op >= 5'o10 && op <= 5'o16) ||
                       (op >= 5'o20 && op <= 5'o31);
  wire [11:0] ea  = (memref && i5) ? ptr[11:0] : y1;
  wire [17:0] mb  = m1({4'd0, ea}, w2);
  localparam logic [15:0] PC1 = 16'd3;               // address after insn

  // One's complement sum with end-around carry, no minus-zero clean-up.
  function automatic logic [17:0] eac(input logic [17:0] a, input logic [17:0] b, input logic c);
    logic [18:0] s;
    s = {1'b0, a} + {1'b0, b} + {18'd0, c};
    eac = s[18] ? s[17:0] + 18'd1 : s[17:0];
  endfunction
  function automatic logic [17:0] clean(input logic [17:0] a);
    clean = (a == ONES) ? 18'd0 : a;
  endfunction
  function automatic logic ovf(input logic [17:0] a, input logic [17:0] b, input logic [17:0] r);
    ovf = (a[17] == b[17]) && (r[17] != a[17]);
  endfunction

  logic [17:0] x_ac, x_io, x_wd, sum, dac, dio;
  logic [15:0] x_pc;
  logic [11:0] x_wa;
  logic [5:0]  x_pf;
  logic [3:0]  n;
  logic [35:0] pair;
  logic        x_ov, x_we, x_ill, x_hlt, skip;
  always_comb begin
    x_ac = ac0; x_io = io0; x_ov = 1'b0; x_pf = 6'd0; x_pc = PC1;
    x_we = 1'b0; x_wa = ea; x_wd = 18'd0; x_ill = 1'b0; x_hlt = 1'b0;
    sum = 18'd0; dac = 18'd0; dio = 18'd0; skip = 1'b0; pair = {ac0, io0};
    n = 4'd0;
    for (int k = 0; k < 9; k++) n = n + {3'd0, insn[k]};
    case (op)
      5'o01: x_ac = ac0 & mb;
      5'o02: x_ac = ac0 | mb;
      5'o03: x_ac = ac0 ^ mb;
      5'o07: begin                                   // cal / jda
        x_we = 1'b1; x_wa = i5 ? y1 : 12'o100; x_wd = ac0;
        x_ac = {2'b00, PC1}; x_pc = {4'd0, x_wa + 12'd1};
      end
      5'o10: x_ac = mb;
      5'o11: x_io = mb;
      5'o12: begin x_we = 1'b1; x_wd = ac0; end
      5'o13: begin x_we = 1'b1; x_wd = {mb[17:12], ac0[11:0]}; end
      5'o14: begin x_we = 1'b1; x_wd = {ac0[17:12], mb[11:0]}; end
      5'o15: begin x_we = 1'b1; x_wd = io0; end
      5'o16: x_we = 1'b1;
      5'o20: begin sum = eac(ac0, mb, 1'b0); x_ov = ovf(ac0, mb, sum); x_ac = clean(sum); end
      5'o21: begin sum = eac(~ac0, mb, 1'b0); x_ov = ovf(~ac0, mb, sum); x_ac = ~sum; end
      5'o22, 5'o23: begin                            // idx, isp
        x_ac = (mb >= 18'o777776) ? mb + 18'd2 : mb + 18'd1;
        x_we = 1'b1; x_wd = x_ac;
        if (op == 5'o23 && !x_ac[17]) x_pc = PC1 + 16'd1;
      end
      5'o24: if (ac0 != mb) x_pc = PC1 + 16'd1;
      5'o25: if (ac0 == mb) x_pc = PC1 + 16'd1;
      5'o26: begin                                   // mus
        sum = io0[0] ? eac(ac0, mb, 1'b0) : ac0;
        x_io = {sum[0], io0[17:1]}; x_ac = {1'b0, sum[17:1]};
      end
      5'o27: begin                                   // dis
        dac = {ac0[16:0], io0[17]}; dio = {io0[16:0], ~ac0[17]};
        x_io = dio;
        x_ac = clean(dio[0] ? eac(dac, ~mb, 1'b0) : eac(dac, mb, 1'b1));
      end
      5'o30: x_pc = {4'd0, ea};
      5'o31: begin x_ac = {2'b00, PC1}; x_pc = {4'd0, ea}; end
      5'o32: begin                                   // skip group; OV and flags are clear
        skip = (insn[10] && !io0[17]) || insn[9] || (insn[8] && ac0[17]) || (insn[7] && !ac0[17]) ||
               (insn[6] && ac0 == 18'd0) || (insn[2:0] != 3'd0) ||
               (insn[5:3] == 3'd7 && ss == 6'd0) ||
               (insn[5:3] != 3'd0 && insn[5:3] != 3'd7 && !ss[insn[5:3] - 3'd1]);
        if (skip ^ i5) x_pc = PC1 + 16'd1;
      end
      5'o33: begin                                   // shifts and rotates, one place at a time
        x_ill = (insn[10:9] == 2'd0) && (n != 4'd0);
        for (int k = 0; k < 9; k++) if (4'(k) < n) begin
          case (insn[12:9])
            4'o01: pair[35:18] = {pair[34:18], pair[35]};
            4'o02: pair[17:0]  = {pair[16:0], pair[17]};
            4'o03: pair        = {pair[34:0], pair[35]};
            4'o05: pair[35:18] = {pair[35], pair[33:18], pair[35]};
            4'o06: pair[17:0]  = {pair[17], pair[15:0], pair[17]};
            4'o07: pair        = {pair[35], pair[33:0], pair[35]};
            4'o11: pair[35:18] = {pair[18], pair[35:19]};
            4'o12: pair[17:0]  = {pair[0], pair[17:1]};
            4'o13: pair        = {pair[0], pair[35:1]};
            4'o15: pair[35:18] = {pair[35], pair[35:19]};
            4'o16: pair[17:0]  = {pair[17], pair[17:1]};
            4'o17: pair        = {pair[35], pair[35:1]};
            default: ;
          endcase
        end
        {x_ac, x_io} = pair;
      end
      5'o34: x_ac = {6'd0, y1} ^ {18{i5}};
      5'o37: begin                                   // operate
        if (insn[11]) x_io = 18'd0;
        if (insn[7])  x_ac = 18'd0;
        if (insn[10]) x_ac = x_ac | tw;
        if (insn[6])  x_ac = x_ac | {2'b00, PC1};
        if (insn[9])  x_ac = ~x_ac;
        x_hlt = insn[8];
        if (insn[3])
          for (int k = 0; k < 6; k++) if (insn[2:0] == 3'd7 || insn[2:0] == 3'(k + 1)) x_pf[k] = 1'b1;
      end
      default: x_ill = 1'b1;                         // 00, 05, 06, 17, 36
    endcase
  end

  // -------------------------------------------------------- environment
  always_comb begin
    assume (op != 5'o04 && op != 5'o35);
    assume (!(memref && i5) || !ptr[12]);
    // One group of opcodes per run (scripts/run_formal.py).
    assume (`GROUP);
  end

  // --------------------------------------------------------- properties
  logic [2:0] traces = 3'd0;
  logic [7:0] cyc = 8'd0;
  logic       wrote = 1'b0;
  wire        done = t && traces == 3'd3;
  always_ff @(posedge clk) if (rst_n) begin
    cyc <= cyc + 8'd1;
    if (t && !traces[2]) traces <= traces + 3'd1;
`ifndef COVER
    if (we && traces <= 3'd3 && !done) begin
      a_write: assert (x_we && !wrote && traces == 3'd3 && ma == {4'd0, x_wa} && y[17:0] == x_wd);
      wrote <= 1'b1;
    end
    if (done) begin
      a_run:   assert (!x_ill && !x_hlt && !halted);
      a_ac:    assert (t_ac == x_ac);
      a_io:    assert (t_io == x_io);
      a_ov:    assert (t_ov == x_ov);
      a_pc:    assert (t_pc == x_pc);
      a_pf:    assert (t_pf == x_pf);
      a_wrote: assert (wrote == x_we);
    end
    // Every instruction finishes, or halts for the right reason, in the bound.
    if (cyc == 8'd`LAST) begin
      a_end:   assert (x_ill ? (halted && illegal) : x_hlt ? (halted && !illegal) : (traces[2] || done));
    end
`else
    // Reachability: each of these must have a counterexample.
    a_cover: assert (!(`COVER));
`endif
  end
endmodule
