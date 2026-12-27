// Loads the state NAME.start and NAME.ram written by tb/oracle.py for an
// archive recorded with --resume-state. Requires instances `dut` (p5_cpu) and
// `bus`, and the VGA observer of tb_replay. Call it while the clock is low,
// right after the last clock of reset. The caches, TLBs and BTB start empty.
function automatic logic [79:0] start_word(input integer f);
    if ($fscanf(f, "%h", start_word) != 1) $fatal(1, "short disk.start");
endfunction
/* verilator lint_off WIDTHTRUNC */
task automatic load_start(input integer f, input string ram_path, output integer first, output integer transfers);
    integer m;
    logic [79:0] w;
    logic [31:0] segs [8][4];
    first = start_word(f);
    transfers = start_word(f);
    m = $fopen(ram_path, "rb");
    if (m == 0 || $fread(ram, m) < 32'h100000) $fatal(1, "missing or short %s", ram_path);
    $fclose(m);
    for (int i = 0; i < RAM; i++) bus.ram[i] = ram[i];
    for (int i = 0; i < 8; i++) dut.core.R[i] = start_word(f);
    dut.core.eip = start_word(f);
    dut.core.eflags = start_word(f);
    dut.core.cr0 = start_word(f);
    dut.core.cr2 = start_word(f);
    dut.core.cr3 = start_word(f);
    dut.core.cr4 = start_word(f);
    for (int i = 0; i < 4; i++) dut.core.dr[i] = start_word(f);
    dut.core.dr[6] = start_word(f);
    dut.core.dr[7] = start_word(f);
    // Selector, base, limit, and the descriptor's attribute dword
    for (int i = 0; i < 8; i++) for (int k = 0; k < 4; k++) segs[i][k] = start_word(f);
    for (int i = 0; i < 6; i++) begin
        dut.core.sel[i] = segs[i][0];
        dut.core.sbase[i] = segs[i][1];
        dut.core.slimit[i] = segs[i][2];
        dut.core.sacc[i] = !dut.core.cr0[0] ? (i == 1 ? 8'h9b : 8'h93) : segs[i][3][15] ? segs[i][3][15:8] : 8'h00;
        dut.core.sbig[i] = segs[i][3][22];
    end
    dut.core.ldtr = segs[6][0];
    dut.core.ldtr_base = segs[6][1];
    dut.core.ldtr_limit_r = segs[6][2];
    dut.core.tr_sel = segs[7][0];
    dut.core.tr_base = segs[7][1];
    dut.core.tr_limit = segs[7][2];
    dut.core.tr_type = segs[7][3][11:8];
    dut.core.cpl_r = !dut.core.cr0[0] ? 2'd0 : dut.core.eflags[17] ? 2'd3 : segs[1][0][1:0];
    dut.core.gdtr_base = start_word(f);
    dut.core.gdtr_limit = start_word(f);
    dut.core.idtr_base = start_word(f);
    dut.core.idtr_limit = start_word(f);
    dut.core.tsc = first;
    w = start_word(f);
    dut.core.fpu.fpuc = w;
    dut.core.fpu.rc = w[11:10];
    dut.core.fpu.pc = w[9:8] == 0 ? 2'd0 : w[9:8] == 2 ? 2'd1 : 2'd2;
    w = start_word(f);
    dut.core.fpu.top = w[13:11];
    dut.core.fpu.fpus = w[15:0] & 16'hc7ff;
    w = start_word(f);
    for (int i = 0; i < 8; i++) dut.core.fpu.empty[i] = w[2*i +: 2] == 2'b11;
    dut.core.fpu.fpip = start_word(f);
    dut.core.fpu.fpcs = start_word(f);
    dut.core.fpu.fpdp = start_word(f);
    dut.core.fpu.fpds = start_word(f);
    for (int i = 0; i < 8; i++) dut.core.fpu.st[i] = start_word(f);
    dut.core.prefetch.fa = dut.core.sbase[1] + dut.core.eip;
    seq_index = start_word(f);
    crtc_index = start_word(f);
    seq_map = start_word(f);
    seq_mode = start_word(f);
    crtc_start = start_word(f);
    dac_write = start_word(f);
    dac_phase = start_word(f);
    for (int i = 0; i < 768; i++) dac[i] = start_word(f);
    // The reference has no planes; its flat memory is the chained view.
    for (int i = 0; i < 65536; i++) planes[i & 3][i >> 2] = ram[32'ha0000 + i];
endtask
/* verilator lint_on WIDTHTRUNC */
