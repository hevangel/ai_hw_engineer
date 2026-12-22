`timescale 1ns / 1ps
package intel_80188_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  class i188_seq_item extends uvm_sequence_item;
    `uvm_object_utils(i188_seq_item)
    string name_tag;
    byte   code[$];
    bit    check_hold;
    bit    check_lock;
    bit    check_relreg;
    bit    check_split;
    bit [15:0] exp_ax, exp_bx, exp_sp, exp_bp, exp_relreg;
    bit        check_regs;

    function new(string name = "i188_seq_item");
      super.new(name);
    endfunction
  endclass

  class i188_obs extends uvm_object;
    `uvm_object_utils(i188_obs)
    string tag;
    bit    saw_ucs, saw_s7_high, saw_hlda, saw_hlda_tristate, saw_lock, halted, fault;
    int    word_writes;
    bit [15:0] ax, bx, sp, bp, relreg;

    function new(string name = "i188_obs");
      super.new(name);
    endfunction
  endclass

  class i188_base_seq extends uvm_sequence #(i188_seq_item);
    `uvm_object_utils(i188_base_seq)
    function new(string name = "i188_base_seq");
      super.new(name);
    endfunction

    task body();
      i188_seq_item it;

      // 1. Reset contract, UCS#, S7=1, RELREG=20FFh
      it = i188_seq_item::type_id::create("reset_ucs_s7");
      it.name_tag = "reset_ucs_s7";
      it.code = '{8'hF4};
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 2. 8-bit bus word split (2 byte writes for MOV [0500h], AX)
      it = i188_seq_item::type_id::create("byte_split_word");
      it.name_tag = "byte_split_word";
      // XOR AX,AX; MOV DS,AX; MOV AX,1234h; MOV [0500h],AX; MOV BX,[0500h]; HLT
      it.code = '{8'h31, 8'hC0, 8'h8E, 8'hD8, 8'hB8, 8'h34, 8'h12,
                  8'hA3, 8'h00, 8'h05, 8'h8B, 8'h1E, 8'h00, 8'h05, 8'hF4};
      it.check_regs = 1'b1; it.check_split = 1'b1;
      it.exp_ax = 16'h1234; it.exp_bx = 16'h1234; it.exp_sp = 16'h0000; it.exp_bp = 16'h0000;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 3. PUSH SP stores decremented SP-2
      it = i188_seq_item::type_id::create("push_sp");
      it.name_tag = "push_sp";
      it.code = '{8'h31, 8'hC0, 8'h8E, 8'hD0, 8'hBC, 8'h00, 8'h01,
                  8'h54, 8'h5B, 8'hF4};
      it.check_regs = 1'b1;
      it.exp_ax = 16'h0000; it.exp_bx = 16'h00FE; it.exp_sp = 16'h0100; it.exp_bp = 16'h0000;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 4. PUSHA / POPA
      it = i188_seq_item::type_id::create("pusha_popa");
      it.name_tag = "pusha_popa";
      it.code = '{8'h31, 8'hC0, 8'h8E, 8'hD0, 8'hBC, 8'h00, 8'h02,
                  8'hB8, 8'h34, 8'h12, 8'hBB, 8'h78, 8'h56, 8'h60,
                  8'h31, 8'hC0, 8'h31, 8'hDB, 8'h61, 8'hF4};
      it.check_regs = 1'b1;
      it.exp_ax = 16'h1234; it.exp_bx = 16'h5678; it.exp_sp = 16'h0200; it.exp_bp = 16'h0000;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 5. ENTER / LEAVE
      it = i188_seq_item::type_id::create("enter_leave");
      it.name_tag = "enter_leave";
      it.code = '{8'h31, 8'hC0, 8'h8E, 8'hD0, 8'hBC, 8'h00, 8'h02,
                  8'hBD, 8'hAA, 8'hAA, 8'hC8, 8'h08, 8'h00, 8'h00,
                  8'h89, 8'hEB, 8'h89, 8'hE0, 8'hC9, 8'hF4};
      it.check_regs = 1'b1;
      it.exp_ax = 16'h01F6; it.exp_bx = 16'h01FE; it.exp_sp = 16'h0200; it.exp_bp = 16'hAAAA;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 6. HOLD / HLDA tri-state
      it = i188_seq_item::type_id::create("hold_hlda");
      it.name_tag = "hold_hlda";
      it.code = '{8'h90, 8'h90, 8'hF4};
      it.check_hold = 1'b1;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 7. LOCK# assertion on LOCK XCHG
      it = i188_seq_item::type_id::create("lock_xchg");
      it.name_tag = "lock_xchg";
      it.code = '{8'h31, 8'hC0, 8'h8E, 8'hD8, 8'hB8, 8'h34, 8'h12,
                  8'hF0, 8'h87, 8'h06, 8'h00, 8'h05, 8'hF4};
      it.check_lock = 1'b1;
      it.exp_relreg = 16'h20FF;
      start_item(it); finish_item(it);

      // 8. RELREG relocation from I/O FF00h to Memory FF000h
      it = i188_seq_item::type_id::create("relreg_mem");
      it.name_tag = "relreg_mem";
      it.code = '{8'hBA, 8'hFE, 8'hFF, 8'hB8, 8'hFF, 8'h30, 8'hEF, 8'hF4};
      it.check_relreg = 1'b1;
      it.exp_relreg = 16'h30FF;
      start_item(it); finish_item(it);
    endtask
  endclass

  class i188_driver extends uvm_driver #(i188_seq_item);
    `uvm_component_utils(i188_driver)
    virtual intel_80188_if vif;
    uvm_analysis_port #(i188_obs) obs_ap;
    byte mem[int unsigned];

    function new(string name, uvm_component parent);
      super.new(name, parent);
      obs_ap = new("obs_ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual intel_80188_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "intel_80188_if not found")
    endfunction

    task tick_x1();
      @(posedge vif.x1_i);
      #1;
    endtask

    task run_phase(uvm_phase phase);
      i188_seq_item it;
      i188_obs ob;
      bit prev_ale, prev_wr_low;
      bit [19:0] latched_addr;
      bit [2:0]  latched_stat;
      int unsigned cycles;

      vif.res_n_i = 0; vif.ardy_i = 1; vif.srdy_i = 1; vif.rd_qsmd_n_i = 1;
      vif.hold_i = 0; vif.nmi_i = 0; vif.int_i = 0; vif.test_n_i = 0;
      vif.drq_i = 0; vif.tmr_in_i = 3; vif.ad_i = 8'h00;

      forever begin
        seq_item_port.get_next_item(it);
        mem.delete();
        mem[20'hFFFF0] = 8'hEA; mem[20'hFFFF1] = 8'h00; mem[20'hFFFF2] = 8'h00;
        mem[20'hFFFF3] = 8'h00; mem[20'hFFFF4] = 8'hF0;
        for (int i = 0; i < it.code.size(); i++) mem[20'hF0000 + i] = it.code[i];

        ob = i188_obs::type_id::create("ob");
        ob.tag = it.name_tag;
        prev_ale = 0; prev_wr_low = 0;
        latched_addr = 0; latched_stat = 3'b111;

        vif.res_n_i = 0; vif.hold_i = 0;
        repeat (6) tick_x1();
        vif.res_n_i = 1;

        cycles = 0;
        while (cycles < 6000 && !vif.halted_o && !vif.fault_o) begin
          if (it.check_hold && cycles == 40) vif.hold_i = 1;
          tick_x1();
          cycles++;

          if (vif.ale_qs0_o && !prev_ale) begin
            latched_addr = {vif.a_s_o, vif.a_high_o, vif.ad_o};
            latched_stat = vif.s_n_o;
            if (latched_stat == 3'b100 || latched_stat == 3'b101)
              vif.ad_i = mem.exists(latched_addr) ? mem[latched_addr] : 8'h90;
          end
          prev_ale = vif.ale_qs0_o;

          if (!vif.wr_qs1_n_o && latched_stat == 3'b110) begin
            mem[latched_addr] = vif.ad_o;
            if (!prev_wr_low && (latched_addr == 20'h00500 || latched_addr == 20'h00501))
              ob.word_writes++;
          end
          prev_wr_low = !vif.wr_qs1_n_o;

          if (!vif.ucs_n_o && latched_addr >= 20'hFFF00) ob.saw_ucs = 1'b1;
          if (vif.s7_o && vif.s7_oe_o) ob.saw_s7_high = 1'b1;
          if (!vif.lock_n_o) ob.saw_lock = 1'b1;
          if (vif.hlda_o) begin
            ob.saw_hlda = 1'b1;
            if (!vif.ad_oe_o && !vif.a_high_oe_o && !vif.s7_oe_o && !vif.s_oe_o &&
                !vif.rd_oe_o && !vif.den_oe_o && !vif.dt_r_oe_o && !vif.lock_oe_o)
              ob.saw_hlda_tristate = 1'b1;
            vif.hold_i = 0;
          end
        end

        ob.halted = vif.halted_o;
        ob.fault  = vif.fault_o;
        ob.ax     = vif.regs_o[15:0];
        ob.bx     = vif.regs_o[63:48];
        ob.sp     = vif.regs_o[79:64];
        ob.bp     = vif.regs_o[95:80];
        ob.relreg = vif.relreg_o;
        obs_ap.write(ob);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class i188_scoreboard extends uvm_component;
    `uvm_component_utils(i188_scoreboard)
    uvm_analysis_imp #(i188_obs, i188_scoreboard) imp;
    int passed;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      imp = new("imp", this);
      passed = 0;
    endfunction

    function void write(i188_obs ob);
      if (!ob.halted || ob.fault)
        `uvm_error("HALT", $sformatf("%s failed to halt cleanly (halted=%0b fault=%0b)", ob.tag, ob.halted, ob.fault))
      else if (ob.tag == "reset_ucs_s7" && (!ob.saw_ucs || !ob.saw_s7_high || ob.relreg != 16'h20FF))
        `uvm_error("UCS", $sformatf("reset_ucs_s7 failed: ucs=%0b s7=%0b relreg=%04h", ob.saw_ucs, ob.saw_s7_high, ob.relreg))
      else if (ob.tag == "byte_split_word" && (ob.ax != 16'h1234 || ob.bx != 16'h1234 || ob.word_writes != 2))
        `uvm_error("SPLIT", $sformatf("byte_split_word failed: ax=%04h bx=%04h writes=%0d", ob.ax, ob.bx, ob.word_writes))
      else if (ob.tag == "push_sp" && (ob.bx != 16'h00FE || ob.sp != 16'h0100))
        `uvm_error("PUSHSP", $sformatf("push_sp mismatch: bx=%04h sp=%04h", ob.bx, ob.sp))
      else if (ob.tag == "pusha_popa" && (ob.ax != 16'h1234 || ob.bx != 16'h5678 || ob.sp != 16'h0200))
        `uvm_error("PUSHA", $sformatf("pusha_popa mismatch: ax=%04h bx=%04h sp=%04h", ob.ax, ob.bx, ob.sp))
      else if (ob.tag == "enter_leave" && (ob.ax != 16'h01F6 || ob.bx != 16'h01FE || ob.sp != 16'h0200 || ob.bp != 16'hAAAA))
        `uvm_error("ENTER", $sformatf("enter_leave mismatch: ax=%04h bx=%04h sp=%04h bp=%04h", ob.ax, ob.bx, ob.sp, ob.bp))
      else if (ob.tag == "hold_hlda" && (!ob.saw_hlda || !ob.saw_hlda_tristate))
        `uvm_error("HOLD", $sformatf("hold_hlda failed: hlda=%0b tri=%0b", ob.saw_hlda, ob.saw_hlda_tristate))
      else if (ob.tag == "lock_xchg" && !ob.saw_lock)
        `uvm_error("LOCK", "lock_xchg failed: LOCK# never asserted")
      else if (ob.tag == "relreg_mem" && ob.relreg != 16'h30FF)
        `uvm_error("RELREG", $sformatf("relreg_mem failed: relreg=%04h", ob.relreg))
      else begin
        passed++;
        `uvm_info("PASS", $sformatf("Scenario %s passed", ob.tag), UVM_LOW)
      end
    endfunction

    function void report_phase(uvm_phase phase);
      if (passed == 8)
        `uvm_info("SUMMARY", "TEST PASSED: 8 UVM 80188 control/boundary scenarios; 0 failures", UVM_NONE)
      else
        `uvm_error("SUMMARY", $sformatf("Expected 8 passed scenarios, got %0d", passed))
    endfunction
  endclass

  class i188_env extends uvm_env;
    `uvm_component_utils(i188_env)
    uvm_sequencer #(i188_seq_item) seqr;
    i188_driver drv;
    i188_scoreboard scb;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      seqr = uvm_sequencer#(i188_seq_item)::type_id::create("seqr", this);
      drv  = i188_driver::type_id::create("drv", this);
      scb  = i188_scoreboard::type_id::create("scb", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(seqr.seq_item_export);
      drv.obs_ap.connect(scb.imp);
    endfunction
  endclass

  class intel_80188_test extends uvm_test;
    `uvm_component_utils(intel_80188_test)
    i188_env env;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      env = i188_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
      i188_base_seq seq;
      phase.raise_objection(this);
      seq = i188_base_seq::type_id::create("seq");
      seq.start(env.seqr);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
