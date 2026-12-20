// pin_predict_check (included inside a testbench that instantiates intel_8080_native as
// `dut`). The native sequencer computes the T1 status word itself when T1 begins while the
// core is still in BOUNDARY (t1_status from int_q, INTE, the EI delay and halt). This
// monitor checks, on every such T1, that the core's own BOUNDARY decision on the next edge
// requests exactly the predicted cycle: same status word, same address, INTA flag equal to
// status bit D0. For a predicted halt cycle the core must stay halted or have begun the 2Bh
// INTA. The same property is a bounded formal assertion in formal/intel_8080_native_props.sv.
// The includer defines PRED_FAIL(msg). +NOPRED disables the check (used by run_negative.sh
// to isolate the XTHL-order finding on the old core, which also fails this check).
int pred_checks = 0;
logic pred_arm = 0, pred_halt = 0;
bit pred_en = 1;
initial if ($test$plusargs("NOPRED")) pred_en = 0;
logic [7:0] pred_st;
logic [15:0] pred_a;
always @(posedge clk) begin
  if (dut.reset_q) pred_arm <= 1'b0;
  else begin
    if (pred_arm && pred_en) begin
      pred_checks <= pred_checks + 1;
      if (pred_halt) begin
        if (!((!dut.c_req && dut.c_halted) || (dut.c_req && dut.c_status == 8'h2b)))
          `PRED_FAIL($sformatf("predicted halt cycle, core req=%b status %02x", dut.c_req, dut.c_status));
      end else if (!dut.c_req || dut.c_status !== pred_st || dut.c_addr !== pred_a ||
                   dut.c_intack !== pred_st[0])
        `PRED_FAIL($sformatf("T1 predicted %02x@%04x, core req=%b %02x@%04x intack=%b",
            pred_st, pred_a, dut.c_req, dut.c_status, dut.c_addr, dut.c_intack));
    end
    pred_arm <= dut.tstate_o == 4'd1 && !dut.c_req;
    pred_halt <= dut.halt_new;
    pred_st <= dut.t1_status;
    pred_a <= dut.c_addr;
  end
end
