// System testbench for the PDP-8 reconstruction.
//
// Plusargs
//   +prog=<hex>     program image, one 12-bit word per line ($readmemh)
//   +start=<n>      decimal address loaded before START
//   +trace=<path>   per-instruction architectural trace (pc ac l)
//   +tty=<path>     printer output bytes
//   +ptp=<path>     punch output bytes
//   +kb=<path>      keyboard input bytes; 0x01 prompt 0x02 records make the
//                   typist wait for the prompt (+kbgap=N cycles between keys,
//                   +kbdone=N stop N cycles after the last key)
//   +lsr=<path>     ASR-33 low-speed reader tape, through the keyboard interface
//   +ptr=<path>     paper-tape reader input bytes
//   +maxcyc=<n>     watchdog
//   +swseq=<hex>    operator switch settings: at each halt, set the switch
//                   register to the next value and press CONTINUE; stop at
//                   the first halt after the list is used up
//   +dt0=<hex> / +dt0out=<hex>  DECtape unit 0 image (12-bit words, 1474x129)
`timescale 1ns/1ps
module tb_top;
  logic clk = 1'b0;
  logic rst_n = 1'b0;

  logic [11:0] sw;
  logic        key_load_addr, key_examine, key_deposit, key_start;
  logic        key_stop, key_cont, key_step;

  logic [11:0] lamp_pc, lamp_ac, lamp_ma, lamp_mb, lamp_display;
  logic        lamp_l, lamp_ion, lamp_run;

  logic [7:0]  kb_data, tty_data, ptr_data, ptp_data;
  logic        kb_valid, kb_ready, kb_take, tty_valid, ptr_valid, ptr_take, ptp_valid;

  logic        clk_tick;
  logic [6:0]  lpt_data;
  logic        lpt_valid;
  int          tickn = 0, tickc = 0, lptf;
  string       lpt_path;

  logic [1:0]  rx_att = 2'b00;
  logic        rx_rd, rx_wr;
  logic [18:0] rx_addr;
  logic [7:0]  rx_wdata, rx_rdata;
  logic [7:0]  rxmem [0:524287];
  string       rx_path, rxo_path, memo_path;
  assign rx_rdata = rxmem[rx_addr];
  always @(posedge clk) if (rx_wr) rxmem[rx_addr] <= rx_wdata;

  logic [3:0]  rk_att = 4'b0000;
  logic        rk_rd, rk_wr;
  logic [22:0] rk_addr;
  logic [15:0] rk_wdata, rk_rdata;
  logic [15:0] rkmem [0:2097151];
  string       rk_path, rko_path;
  assign rk_rdata = rkmem[rk_addr[20:0]];
  always @(posedge clk) if (rk_wr) rkmem[rk_addr[20:0]] <= rk_wdata;

  // ---- magnetic tape model (SIMH .tap container, one drive)
  logic        mt_att = 1'b0, mt_wrp = 1'b0;
  logic        mt_go, mt_we, mt_ack = 1'b0, mt_eot = 1'b0;
  logic [2:0]  mt_cmd, mt_res = 3'd0;
  logic [15:0] mt_len, mt_rlen = 16'd0, mt_addr;
  logic [7:0]  mt_wdata, mt_rdata;
  logic [7:0]  tapemem [0:1048575];
  logic [7:0]  stage   [0:65535];
  int          tape_pos = 0, tape_end = 0;
  string       mt_path, mto_path;
  assign mt_rdata = stage[mt_addr];
  always @(posedge clk) if (mt_we) stage[mt_addr] <= mt_wdata;
  function automatic int tape_len32(input int at);
    tape_len32 = {tapemem[at+3], tapemem[at+2], tapemem[at+1], tapemem[at]};
  endfunction
  always @(posedge clk) begin
    mt_ack <= 1'b0;
    if (mt_go) begin
      mt_ack <= 1'b1; mt_res <= 3'd0; mt_rlen <= 16'd0;
      case (mt_cmd)
        3'd1, 3'd4: begin   // read / space forward
          if (tape_pos + 4 > tape_end) mt_res <= 3'd2;
          else begin
            int l;
            l = tape_len32(tape_pos);
            if (l == 0) begin tape_pos = tape_pos + 4; mt_res <= 3'd1; end
            else begin
              if (mt_cmd == 3'd1) for (int k = 0; k < l; k++) stage[k] = tapemem[tape_pos + 4 + k];
              mt_rlen <= l[15:0];
              tape_pos = tape_pos + 8 + ((l + 1) & ~1);
            end
          end
        end
        3'd2: begin         // write record
          int l;
          l = mt_len;
          {tapemem[tape_pos+3], tapemem[tape_pos+2], tapemem[tape_pos+1], tapemem[tape_pos]} = l;
          for (int k = 0; k < l; k++) tapemem[tape_pos + 4 + k] = stage[k];
          if (l & 1) tapemem[tape_pos + 4 + l] = 8'h00;
          {tapemem[tape_pos+7+((l+1)&~1)], tapemem[tape_pos+6+((l+1)&~1)],
           tapemem[tape_pos+5+((l+1)&~1)], tapemem[tape_pos+4+((l+1)&~1)]} = l;
          tape_pos = tape_pos + 8 + ((l + 1) & ~1);
          tape_end = tape_pos;
        end
        3'd3: begin         // write tape mark
          {tapemem[tape_pos+3], tapemem[tape_pos+2], tapemem[tape_pos+1], tapemem[tape_pos]} = 32'd0;
          tape_pos = tape_pos + 4; tape_end = tape_pos;
        end
        3'd5: begin         // space reverse
          if (tape_pos == 0) mt_res <= 3'd3;
          else begin
            int l;
            l = tape_len32(tape_pos - 4);
            if (l == 0) begin tape_pos = tape_pos - 4; mt_res <= 3'd1; end
            else tape_pos = tape_pos - 8 - ((l + 1) & ~1);
          end
        end
        3'd6: tape_pos = 0;
        default: ;
      endcase
    end
  end

  // ---- DECtape model (12b format: 1474 blocks x 129 words, unit 0)
  // Units 0-7: +dtN=hex attaches unit N, +dtNout=hex writes it back,
  // +dtwlk=MASK write-locks units (bit N = unit N).
  localparam int DTW = 190146;
  logic [7:0]  dt_att = 8'd0, dt_wlk = 8'd0;
  logic [20:0] dt_addr;
  logic [11:0] dt_wdata, dt_rdata;
  logic        dt_we;
  logic [11:0] dtmem [0:8*DTW-1];
  logic [11:0] dtone [0:DTW-1];
  string       dt_path, dto_path;
  assign dt_rdata = (dt_addr < 21'(8 * DTW)) ? dtmem[dt_addr] : 12'd0;
  always @(posedge clk) if (dt_we && dt_addr < 21'(8 * DTW)) dtmem[dt_addr] <= dt_wdata;

  logic        load_we;
  logic [11:0] load_addr, load_data;

  logic [11:0] dbg_pc, dbg_ac;
  logic        dbg_l, dbg_retire;

  pdp8_top dut (
      .clk_i(clk), .rst_n_i(rst_n),
      .sw_i(sw),
      .key_load_addr_i(key_load_addr), .key_examine_i(key_examine),
      .key_deposit_i(key_deposit), .key_start_i(key_start),
      .key_stop_i(key_stop), .key_cont_i(key_cont), .key_step_i(key_step),
      .lamp_pc_o(lamp_pc), .lamp_ac_o(lamp_ac), .lamp_ma_o(lamp_ma),
      .lamp_mb_o(lamp_mb), .lamp_display_o(lamp_display),
      .lamp_l_o(lamp_l), .lamp_ion_o(lamp_ion), .lamp_run_o(lamp_run),
      .kb_data_i(kb_data), .kb_valid_i(kb_valid), .kb_ready_o(kb_ready),
      .kb_take_o(kb_take),
      .tty_data_o(tty_data), .tty_valid_o(tty_valid),
      .ptr_data_i(ptr_data), .ptr_valid_i(ptr_valid), .ptr_take_o(ptr_take),
      .ptp_data_o(ptp_data), .ptp_valid_o(ptp_valid),
      .rx_att_i(rx_att), .rx_media_rd_o(rx_rd), .rx_media_wr_o(rx_wr),
      .rx_media_addr_o(rx_addr), .rx_media_wdata_o(rx_wdata), .rx_media_rdata_i(rx_rdata),
      .rk_att_i(rk_att), .rk_media_rd_o(rk_rd), .rk_media_wr_o(rk_wr),
      .rk_media_addr_o(rk_addr), .rk_media_wdata_o(rk_wdata), .rk_media_rdata_i(rk_rdata),
      .mt_att_i(mt_att), .mt_wrp_i(mt_wrp), .mt_tape_go_o(mt_go), .mt_tape_cmd_o(mt_cmd),
      .mt_tape_len_o(mt_len), .mt_tape_ack_i(mt_ack), .mt_tape_res_i(mt_res),
      .mt_tape_rlen_i(mt_rlen), .mt_tape_eot_i(mt_eot), .mt_tape_addr_o(mt_addr),
      .mt_tape_wdata_o(mt_wdata), .mt_tape_we_o(mt_we), .mt_tape_rdata_i(mt_rdata),
      .dt_att_i(dt_att), .dt_wlk_i(dt_wlk), .dt_media_addr_o(dt_addr), .dt_media_rdata_i(dt_rdata),
      .dt_media_wdata_o(dt_wdata), .dt_media_we_o(dt_we),
      .clk_tick_i(clk_tick), .lpt_data_o(lpt_data), .lpt_valid_o(lpt_valid),
      .load_we_i(load_we), .load_addr_i(load_addr), .load_data_i(load_data),
      .dbg_pc_o(dbg_pc), .dbg_ac_o(dbg_ac), .dbg_l_o(dbg_l),
      .dbg_retire_o(dbg_retire)
  );

  always #5 clk = ~clk;

  // Optional line-frequency tick every +tick=N clock cycles.
  always @(posedge clk) begin
    clk_tick <= 1'b0;
    if (tickn > 0) begin
      if (tickc + 1 >= tickn) begin tickc <= 0; clk_tick <= 1'b1; end
      else tickc <= tickc + 1;
    end
  end
  always @(posedge clk) if (lpt_valid && lptf != 0) $fwrite(lptf, "%c", lpt_data);

  logic [11:0] prog[0:4095];
  logic [7:0]  kb_mem[0:65535];
  logic [7:0]  ptr_mem[0:65535];

  longint nrows = 0, tmax = 64'h7fffffffffffffff;
  int last_pc = 0;
  string prog_path, trace_path, tty_path, ptp_path, kb_path, ptr_path;
  int    start_addr, switch_value;
  longint maxcyc;
  int    kb_len, ptr_len, kb_pos, ptr_pos;
  // Typist model (+kbgap=N): at most one keyboard character every N cycles
  // (an ASR-33 sends ten a second). A byte 0x01 in the keyboard file starts a
  // prompt that runs to the next 0x02: typing pauses until the teleprinter's
  // last output characters (parity bit dropped) match it, as a person waits
  // for FOCAL's '*' or a program's question before typing the next line.
  int    kb_gap, kb_wait, kb_done_n, kb_done_c;
  bit    kb_raw;   // +lsr: ASR-33 low-speed reader tape, no prompt records
  logic [7:0] out_hist[0:31];
  function automatic bit prompt_seen(int at);
    int e, n;
    e = at + 1;
    while (e < kb_len && kb_mem[e] != 8'h02) e++;
    n = e - at - 1;
    if (n > 32) return 1'b0;
    for (int k = 0; k < n; k++)
      if (out_hist[32 - n + k] != (kb_mem[at + 1 + k] & 8'h7f)) return 1'b0;
    return 1'b1;
  endfunction
  function automatic int prompt_end(int at);
    int e;
    e = at + 1;
    while (e < kb_len && kb_mem[e] != 8'h02) e++;
    return e + 1;
  endfunction
  longint cycles;
  int    running_seen;
  bit    tracing;
  int    tf, ttyf, ptpf;
  logic [11:0] swseq [0:63];
  int    sq_len, sq_pos;
  string sq_path;
  int    i, code;

  initial begin
    if (!$value$plusargs("prog=%s", prog_path)) begin
      $display("FAIL: +prog is required");
      $finish;
    end
    if (!$value$plusargs("trace=%s", trace_path)) trace_path = "trace.txt";
    void'($value$plusargs("tracemax=%d", tmax));
    void'($value$plusargs("tick=%d", tickn));
    for (int q = 0; q < 524288; q++) rxmem[q] = 8'h00;
    if ($value$plusargs("rx0=%s", rx_path)) begin
      $readmemh(rx_path, rxmem);
      rx_att = 2'b01;
    end
    for (int q = 0; q < 2097152; q++) rkmem[q] = 16'h0000;
    if ($value$plusargs("rk0=%s", rk_path)) begin
      $readmemh(rk_path, rkmem);
      rk_att = 4'b0001;
    end
    for (int q = 0; q < 1048576; q++) tapemem[q] = 8'h00;
    if ($value$plusargs("mt0=%s", mt_path)) begin
      int tl;
      $readmemh(mt_path, tapemem);
      mt_att = 1'b1;
      if ($value$plusargs("mt0len=%d", tl)) tape_end = tl;
    end
    for (int q = 0; q < 8 * DTW; q++) dtmem[q] = 12'd0;
    for (int u = 0; u < 8; u++) begin
      if ($value$plusargs($sformatf("dt%0d=%%s", u), dt_path)) begin
        for (int q = 0; q < DTW; q++) dtone[q] = 12'd0;
        $readmemh(dt_path, dtone);
        for (int q = 0; q < DTW; q++) dtmem[u * DTW + q] = dtone[q];
        dt_att[u] = 1'b1;
      end
    end
    begin
      int wl;
      if ($value$plusargs("dtwlk=%d", wl)) dt_wlk = 8'(wl);
    end
    lptf = 0;
    if ($value$plusargs("lpt=%s", lpt_path)) lptf = $fopen(lpt_path, "w");
    if (!$value$plusargs("tty=%s", tty_path)) tty_path = "tty.bin";
    if (!$value$plusargs("ptp=%s", ptp_path)) ptp_path = "ptp.bin";
    kb_len = 0;
    ptr_len = 0;
    // +lsr=FILE: the ASR-33's own low-speed reader. Its frames reach the
    // processor through the keyboard interface (device 03), one per read,
    // exactly as typed characters do; unlike +kb the file has no prompt
    // records, so every byte value is tape data.
    kb_raw = 0;
    if ($value$plusargs("lsr=%s", kb_path)) kb_raw = 1;
    if (kb_raw || $value$plusargs("kb=%s", kb_path)) begin
      code = $fopen(kb_path, "rb");
      while (!$feof(code)) begin
        i = $fgetc(code);
        if (i >= 0) begin kb_mem[kb_len] = i[7:0]; kb_len = kb_len + 1; end
      end
      $fclose(code);
    end
    if ($value$plusargs("ptr=%s", ptr_path)) begin
      code = $fopen(ptr_path, "rb");
      while (!$feof(code)) begin
        i = $fgetc(code);
        if (i >= 0) begin ptr_mem[ptr_len] = i[7:0]; ptr_len = ptr_len + 1; end
      end
      $fclose(code);
    end
    if (!$value$plusargs("start=%d", start_addr)) start_addr = 0;
    if (!$value$plusargs("sw=%d", switch_value)) switch_value = 0;
    if (!$value$plusargs("maxcyc=%d", maxcyc)) maxcyc = 200000;
    if (!$value$plusargs("kbgap=%d", kb_gap)) kb_gap = 0;
    if (!$value$plusargs("kbdone=%d", kb_done_n)) kb_done_n = 0;
    sq_len = 0; sq_pos = 0;
    if ($value$plusargs("swseq=%s", sq_path)) begin
      int sqf, v;
      sqf = $fopen(sq_path, "r");
      while (sq_len < 64 && $fscanf(sqf, "%h", v) == 1) begin
        swseq[sq_len] = 12'(v);
        sq_len++;
      end
      $fclose(sqf);
    end
    kb_done_c = 0;
    kb_wait = 0;
    for (int k = 0; k < 32; k++) out_hist[k] = 8'h00;

    $readmemh(prog_path, prog);

    tf   = $fopen(trace_path, "w");
    ttyf = $fopen(tty_path, "wb");
    ptpf = $fopen(ptp_path, "wb");

    sw = 12'd0;
    key_load_addr = 0; key_examine = 0; key_deposit = 0; key_start = 0;
    key_stop = 0; key_cont = 0; key_step = 0;
    load_we = 0; load_addr = 0; load_data = 0;
    kb_pos = 0; ptr_pos = 0;
    tracing = 0;

    repeat (4) @(posedge clk);
    rst_n = 1'b1;

    // Load the image through the debug port.
    for (i = 0; i < 4096; i = i + 1) begin
      @(posedge clk); #1;
      if (prog[i] !== 12'hxxx) begin
        load_we = 1'b1; load_addr = i[11:0]; load_data = prog[i];
      end else begin
        load_we = 1'b0;
      end
    end
    @(posedge clk); #1; load_we = 1'b0;

    // LOAD ADDRESS then START, through the real front-panel path.
    @(posedge clk); #1;
    sw = start_addr[11:0];
    key_load_addr = 1'b1;
    repeat (3) @(posedge clk);
    #1; key_load_addr = 1'b0;
    repeat (2) @(posedge clk);
    tracing = 1'b1;
    sw = switch_value[11:0];
    #1; key_start = 1'b1;
    repeat (3) @(posedge clk);
    #1; key_start = 1'b0;

    cycles = 0;
    running_seen = 0;
    while (cycles < maxcyc) begin
      @(posedge clk);
      cycles = cycles + 1;
      if (lamp_run === 1'b1) running_seen = 1;
      if (running_seen != 0 && lamp_run === 1'b0) begin
        if (sq_pos >= sq_len) break;
        // Operator: next switch setting, then CONTINUE on the panel.
        $display("HALT %0d: switches %o, CONTINUE", sq_pos + 1, swseq[sq_pos]);
        #1; sw = swseq[sq_pos];
        sq_pos = sq_pos + 1;
        repeat (2) @(posedge clk);
        #1; key_cont = 1'b1;
        repeat (3) @(posedge clk);
        #1; key_cont = 1'b0;
        running_seen = 0;
        cycles = cycles + 5;
      end
      // +kbdone=N: stop N cycles after the keyboard file is used up (for
      // programs such as FOCAL that wait for input instead of halting).
      if (kb_done_n > 0 && kb_len > 0 && kb_pos >= kb_len) begin
        if (kb_done_c >= kb_done_n) begin
          $display("PASS: keyboard input done; stopped after %0d cycles", cycles);
          break;
        end
        kb_done_c = kb_done_c + 1;
      end
    end

    if (cycles >= maxcyc)
      $display("FAIL: watchdog expired after %0d cycles", cycles);
    else
      $display("PASS: stopped after %0d cycles", cycles);
    $display("LAST rows=%0d pc=%0d", nrows, last_pc);
    $display("HALTSTATE ac=%0d l=%0d", dbg_ac, dbg_l);
    $fclose(tf); $fclose(ttyf); $fclose(ptpf);
    if (lptf != 0) $fclose(lptf);
    if ($value$plusargs("memout=%s", memo_path)) $writememh(memo_path, dut.u_core.mem);
    if ($value$plusargs("mt0out=%s", mto_path)) $writememh(mto_path, tapemem);
    if (mt_att) $display("MTEND %0d", tape_end);
    for (int u = 0; u < 8; u++)
      if ($value$plusargs($sformatf("dt%0dout=%%s", u), dto_path)) begin
        for (int q = 0; q < DTW; q++) dtone[q] = dtmem[u * DTW + q];
        $writememh(dto_path, dtone);
      end
    if ($value$plusargs("rk0out=%s", rko_path)) $writememh(rko_path, rkmem);
    if ($value$plusargs("rx0out=%s", rxo_path)) $writememh(rxo_path, rxmem);
    $finish;
  end

  always @(posedge clk) begin
    if (tracing && dbg_retire) begin
      if (nrows < tmax) $fdisplay(tf, "%0d %0d %0d", dbg_pc, dbg_ac, dbg_l);
      nrows <= nrows + 1;
      last_pc <= dbg_pc;
    end
  end

  always @(posedge clk) begin
    if (kb_take) begin
      // A prompt counts only if printed after the last keystroke.
      for (int k = 0; k < 32; k++) out_hist[k] <= 8'h00;
    end else if (tty_valid) begin
      for (int k = 0; k < 31; k++) out_hist[k] <= out_hist[k + 1];
      out_hist[31] <= tty_data & 8'h7f;
    end
    if (tty_valid) $fwrite(ttyf, "%c", tty_data);
    if (ptp_valid) $fwrite(ptpf, "%c", ptp_data);
    if (!kb_raw && kb_pos < kb_len && kb_mem[kb_pos] == 8'h01) begin
      if (prompt_seen(kb_pos)) kb_pos <= prompt_end(kb_pos);
    end else if (kb_take && kb_pos < kb_len) begin
      kb_pos <= kb_pos + 1;
      kb_wait <= kb_gap;
    end else if (kb_wait > 0) kb_wait <= kb_wait - 1;
    if (ptr_take && ptr_pos < ptr_len) ptr_pos <= ptr_pos + 1;
  end

  always_comb begin
    if (kb_pos < kb_len && (kb_raw || kb_mem[kb_pos] != 8'h01) && kb_wait == 0) begin
      kb_valid = 1'b1;
      kb_data  = kb_mem[kb_pos];
    end else begin
      kb_valid = 1'b0;
      kb_data  = 8'h00;
    end
    if (ptr_pos < ptr_len) begin
      ptr_valid = 1'b1;
      ptr_data  = ptr_mem[ptr_pos];
    end else begin
      ptr_valid = 1'b0;
      ptr_data  = 8'h00;
    end
  end
endmodule
