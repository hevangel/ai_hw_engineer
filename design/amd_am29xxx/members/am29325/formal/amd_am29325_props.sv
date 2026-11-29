// Formal properties for the Am29325. Included inside amd_am29325 under
// `ifdef FORMAL. These check the register/enable/hold/feedthrough
// contracts of the datapath independently of the ALU case analysis; the
// ALU arithmetic itself is verified by the lockstep vectors against the
// transcribed datasheet examples (documented scope, plans/testplan.md).
//
// Under clk2fflogic the formal may change input pins mid-cycle (at the
// falling edge or between steps), so no assertion may compare a flop
// against a $past-sampled INPUT (inputs are volatile between posedges).
// The commit contract is therefore expressed with a shadow register
// that samples the same pre-edge values the D-inputs see at each edge.
// Freeze contracts only relate flops to flops and stay $past-based.
logic exp_valid = 1'b0;
logic [31:0] exp_r = 32'h0, exp_s = 32'h0, exp_f = 32'h0;
logic [5:0]  exp_flags = 6'h0;

wire mode16_w = s1632_i & ~onebus_i;
wire onebus_w = onebus_i & ~s1632_i;

// operating restrictions from the datasheet: I3 must stay low under
// FT1; I4 must stay low under FT0; S16/32 and ONEBUS are never high
// together
always @* begin
  assume (!(ft1_i && i3_i));
  assume (!(ft0_i && i4_i));
  assume (!(s1632_i && onebus_i));
end

// combinational contracts: ALU port muxes and the pad split
always @* begin
  assert (alu_r == (ft0_i ? r_bus_i : r_q));
  assert (alu_s == (i3_i ? f_q : (ft0_i ? s_bus_i : s_q)));
  if (oe_i) begin
    assert (f_oe_o == 1'b0);
    assert (f_o == 32'b0);
  end else begin
    assert (f_oe_o == 1'b1);
    if (mode16_w) begin
      assert (f_o == {16'b0, (clk ? fout_live[15:0] : fout_live[31:16])});
    end else begin
      assert (f_o == (ft1_i ? alu_f : f_q));
    end
  end
  assert (flag_o == (ft1_i ? alu_flags : flags_q));
end

always @(posedge clk) begin
  // commit contract via the shadow: exp_* sampled the same pre-edge
  // values the D-inputs saw at the previous edge (the freeze semantics
  // live in the shadow's else-branches)
  if (exp_valid) begin
    assert (r_q == exp_r);
    assert (s_q == exp_s);
    assert (f_q == exp_f);
    assert (flags_q == exp_flags);
  end

  // shadow: mirror this edge's commit muxes from the pre-edge view
  exp_valid <= 1'b1;
  exp_r <= ft0_i ? r_bus_i
                 : (!enr_ni ? (i4_i ? alu_f
                                    : (mode16_w ? {r_bus_i[31:16], r_lsb_q}
                                                : r_bus_i))
                            : r_q);
  exp_s <= ft0_i ? s_bus_i
                 : (!ens_ni ? (onebus_w ? s_hold_q
                                        : (mode16_w ? {s_bus_i[31:16],
                                                         s_lsb_q}
                                                    : s_bus_i))
                            : s_q);
  exp_f <= !enf_ni ? alu_f : f_q;
  exp_flags <= alu_flags;
end

// cover: every operation class in both formats, each I/O mode,
// feedthrough, enables and the exception flag classes
always @(posedge clk) begin
  if (exp_valid) begin
    cover (op_i <= 3'd1 && ieee_i);
    cover (op_i <= 3'd1 && !ieee_i);
    cover (op_i == 3'd2 && ieee_i);
    cover (op_i == 3'd2 && !ieee_i);
    cover (op_i == 3'd3 && ieee_i);
    cover (op_i == 3'd3 && !ieee_i);
    cover (op_i == 3'd4);
    cover (op_i == 3'd5);
    cover (op_i == 3'd6);
    cover (op_i == 3'd7);
    cover (onebus_w);
    cover (mode16_w);
    cover (ft0_i);
    cover (ft1_i);
    cover (i3_i);
    cover (i4_i);
    cover (!enr_ni);
    cover (!ens_ni);
    cover (!enf_ni);
    cover (oe_i);
    cover (alu_flags[0]);            // invalid
    cover (alu_flags[2]);            // nan / reserved result
    cover (alu_flags[3]);            // overflow
    cover (alu_flags[4]);            // underflow
    cover (alu_flags[5]);            // zero
  end
end

// falling-edge capture paths exercised
always @(negedge clk) begin
  cover (onebus_w);
  cover (mode16_w);
end
