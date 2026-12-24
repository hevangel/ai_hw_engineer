// Joint test of the bus interface unit and the memory control unit: three processor
// modules, four memory buses, and four memory modules with real 43205 cores. Every
// processor module has a master and a checker BIU on each bus. The processors are models
// that follow 171873-001; everything else on the memory buses is the RTL of the two chips.
//
// Each processor keeps a private copy of what it has written and compares all it reads.
// Shared counters test read-modify-write accesses. Faults come from the wires: the test
// never looks inside a chip to decide what should happen, only to compare the error logs.
//
// With the macro PADS the same test runs on the complete chips, 64 pins each, with the
// clock edges of the data sheet. CLKB rises a quarter of a clock after CLKA.

/* verilator lint_off DECLFILENAME */
/* verilator lint_off BLKSEQ */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PINCONNECTEMPTY */
// A shared bus is a loop of drivers and receivers on the board.
/* verilator lint_off UNOPTFLAT */
module tb_joint_array (
    input  logic        clk, ras, we, dein, slad_oe,
    input  logic        save, restore,     // the contents, to save clearing them again
    input  logic [19:0] slad_out,
    output logic [19:0] slad_in
);
    logic [39:0] mem [1 << 16], copy [1 << 16];
    logic [15:0] cell_addr;
    logic [19:0] first_half;
    logic        ras_q = 0, dein_q = 0;
    always_comb slad_in = (dein && ras_q)
        ? (dein_q ? mem[cell_addr][19:0] : mem[cell_addr][39:20]) : 20'hFFFFF;
    always @(posedge clk) begin
        ras_q <= ras;
        dein_q <= dein;
        first_half <= slad_out;
        if (ras && !ras_q) cell_addr <= slad_out[15:0];
        if (we && slad_oe) mem[cell_addr] <= {first_half, slad_out};
        if (save) copy = mem;
        if (restore) mem = copy;
    end
endmodule

// With GDP_BUS the processors drive their pins through intel_43202_bus and
// intel_43201_monitor (run by the 43202 scripts); otherwise they are plain models.
module tb_intel_43204_joint;
    localparam int M = 3;                  // processor modules
    localparam int B = 4;                  // buses, and memory modules

    logic clk = 0;
    always #20 clk = !clk;
    logic clkb = 0;
    always @(clk) clkb <= #10 clk;
    longint cycle = 0;
    always @(posedge clk) cycle++;
    int checks = 0, failures = 0;
    logic show = 0;
    function automatic void check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 15) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endfunction

    // ------------------------------------------------------------- the wires
    logic        init = 0, params = 0, d1 = 0, d2 = 0;
    logic [15:0] macd [B], x_macd [B];     // x_*: disturbance of the wire
    logic [2:0]  ctl [B];
    logic [1:0]  chk [B], x_chk [B];
    logic        nreq [B], rq [B], cont [B], berl [B], x_berl [B];
    logic [1:0]  berl2 [B], b_low [B], b_high [B];  // the two copies of BERL and their faults
    // Of each BIU: module, bus, component (0 is the master)
    logic [15:0] c_macd [M][B][2], x_out [M][B];
    logic [2:0]  c_ctl [M][B][2];
    logic [1:0]  c_chk [M][B][2];
    logic        c_out [M][B][2], c_nreq [M][B][2], c_rq [M][B][2], c_berl [M][B][2];
    logic        c_merl [M][B][2], c_low [M][B][2], c_mmal [M][B][2], c_mmah [M][B][2];
    logic        c_bchk [M][B][2], c_clr [M][B][2], c_master [M][B][2], x_nreq [M][B];
    logic [15:0] c_acd [M][B][2];
    logic [1:0]  c_oe [M][B][2];
    logic [15:0] c_log [M][B][2];
    logic [1:0]  c_phase [M][B][2];
    logic [7:0]  c_state [M][B][2];
    logic        q_low [M][B][2];
    logic [15:0] q_acd [M][B][2];
    logic [1:0]  q_oe [M][B][2];
    // Memory modules
    logic [15:0] r_macd [B];
    logic [2:0]  r_ctl [B];
    logic [1:0]  r_chk [B];
    logic        r_out [B], r_berl [B], r_sel [B], r_clear [B];
    logic [15:0] r_log [B];
    logic [3:0]  r_state [B];
    // Processors
    logic [15:0] cpu_acd [M], acd [M];
    logic        cpu_drive [M], cpu_prq [M], prq [M], ics [M], mmal [M], mmah [M], merl [M];
    logic        x_merl [M];
    logic        paired = 0;               // module 2 follows processor 1
    logic        dead [M];                 // the module has been switched off
    function automatic int seen_by(input int p); // module that serves the processor
        return paired && p == 1 && dead[1] ? 2 : p;
    endfunction
    function automatic logic gone(input int p);
        return dead[seen_by(p)];
    endfunction
    function automatic int cpu_of(input int m);
        return paired && m == 2 ? 1 : m;
    endfunction
    function automatic logic [1:0] parity(input logic [15:0] d, input logic [2:0] c);
        int odd, even;
        odd = int'(c[1]);
        even = int'(c[2]) + int'(c[0]);
        for (int i = 0; i < 16; i++) if (i % 2 == 1) odd += int'(d[i]); else even += int'(d[i]);
        parity = {odd % 2 == 1, even % 2 == 0};
    endfunction
    function automatic int mcu_bus(input int c);
        return {30'd0, r_sel[c], c[0]};
    endfunction
    function automatic logic [15:0] init_acd(input int m);
        logic [5:0] id;
        id = 6'(5 + 9 * m);
        // Processor ID with the module ID in its low bits; redundant buses; GDP
        return {2'b01, id, 1'b1, 1'b0, 3'b001, 1'b0, ^id, 1'b0};
    endfunction

    int drivers [B];
    always_comb begin
        for (int b = 0; b < B; b++) begin
            int n;
            macd[b] = '1; ctl[b] = '1; chk[b] = '1;
            nreq[b] = 0; berl[b] = 0;
            n = 0;
            drivers[b] = 0;
            for (int m = 0; m < M; m++) begin
                if (c_out[m][b][0]) begin
                    macd[b] &= c_macd[m][b][0] ^ x_out[m][b];
                    ctl[b]  &= c_ctl[m][b][0];
                    chk[b]  &= c_chk[m][b][0];
                    drivers[b]++;
                end
                nreq[b] |= c_nreq[m][b][0] ^ x_nreq[m][b];
                n += int'(c_rq[m][b][0]);
                berl[b] |= c_berl[m][b][0] || c_berl[m][b][1];
            end
            for (int c = 0; c < B; c++) if (mcu_bus(c) == b) begin
                if (r_out[c]) begin
                    macd[b] &= r_macd[c];
                    ctl[b]  &= r_ctl[c];
                    chk[b]  &= r_chk[c];
                    drivers[b]++;
                end
                berl[b] |= r_berl[c];
            end
            macd[b] ^= x_macd[b];
            chk[b]  ^= x_chk[b];
            berl[b]  = berl[b] ^ x_berl[b];
            berl2[b] = ({2{berl[b]}} & ~b_low[b]) | b_high[b];
            rq[b]   = n >= 1;
            cont[b] = n >= 2;
        end
        for (int m = 0; m < M; m++) begin
            ics[m] = 1; mmal[m] = 0; mmah[m] = 0; merl[m] = 0;
            acd[m] = '1;
            for (int b = 0; b < B; b++) for (int k = 0; k < 2; k++) begin
                if (q_low[m][b][k]) ics[m] = 0;
`ifndef PADS
                mmal[m] |= c_mmal[m][b][k];
                mmah[m] |= c_mmah[m][b][k];
`endif
                merl[m] |= c_merl[m][b][k];
                for (int i = 0; i < 2; i++)
                    if (q_oe[m][b][k][i]) acd[m][8*i +: 8] &= q_acd[m][b][k][8*i +: 8];
            end
            merl[m] ^= x_merl[m];
            if (cpu_drive[cpu_of(m)]) acd[m] = cpu_acd[cpu_of(m)];
            prq[m] = cpu_prq[cpu_of(m)];
            if (init) acd[m] = init_acd(m);
        end
    end
`ifdef PADS
    tri1 [M-1:0] mmal_n, mmah_n;
    // The inputs of the 43204 are valid for 4 units before and after their edge, a tenth of
    // a clock, and carry noise the rest of the time. The value is that before the edge.
    logic        win_a = 1, win_b = 0, win_f = 0;   // around CLKA rise, CLKB rise, CLKA fall
    logic [15:0] noise = 0;
    always @(posedge clk) begin
        #4 win_a = 0; noise = 16'($urandom);
        #2 win_b = 1;
        #8 win_b = 0;
        #2 win_f = 1;
        #8 win_f = 0; noise = 16'($urandom);
        #12 win_a = 1;
    end
    // Outputs change only after their edge.
    int n_edges [4];
    function automatic void edge_at(input int want, input int kind, input string what);
        if (init || !watch) return;
        n_edges[kind]++;
        check(int'(($time + 20) % 40) == want, $sformatf("%s changes at %0d of 40, not %0d", what, ($time + 20) % 40, want));
    endfunction
`else
    always @(posedge clk) begin
        q_low <= c_low;
        q_acd <= c_acd;
        q_oe  <= c_oe;
    end
`endif

    for (genvar m = 0; m < M; m++) begin : module_
        for (genvar b = 0; b < B; b++) begin : bus_
            for (genvar k = 0; k < 2; k++) begin : part
                logic [15:0] in_macd;
                logic [2:0]  in_ctl;
                logic [1:0]  in_chk;
                // A module that drives sees its own pins, not the wire behind the buffers.
                logic mine;
                assign mine = c_out[m][b][0];
                assign in_macd = init ? {5'b01101, 3'(b), 8'h5A} : mine ? c_macd[m][b][0] ^ x_out[m][b] : macd[b];
                assign in_ctl  = init ? 3'b111 : mine ? c_ctl[m][b][0] : ctl[b];
                assign in_chk  = init ? parity({5'b01101, 3'(b), 8'h5A}, 3'b111) : mine ? c_chk[m][b][0] : chk[b];
`ifdef PADS
                // Each chip has its own pins. Where it does not drive, the board does.
                wire  [15:0] p_acd, p_macd;
                wire  [2:0]  p_ctl;
                wire  [1:0]  p_chk;
                wire         p_out, p_nreq, p_rq, p_bchk, icsout_n, merlout_n, p_berl_n;
                logic        drives;
                assign drives = k == 0 && p_out;
                logic [15:0] v_acd, v_macd;
                logic [2:0]  v_ctl;
                logic [1:0]  v_chk, v_berl;
                logic        v_prq, v_ics, v_merl, v_out, v_bchk, v_rq, v_cont, v_nreq, v_nreqout, v_rqout;
                always @(posedge win_a) {v_macd, v_ctl, v_chk, v_out, v_bchk, v_merl, v_berl}
                    <= {in_macd, in_ctl, in_chk, c_out[m][b][0], c_bchk[m][b][0], merl[m], berl2[b]};
                always @(posedge win_b) {v_acd, v_prq, v_ics} <= {acd[m] | 16'(init && k == 0), prq[m], ics[m]};
                always @(posedge win_f) {v_rq, v_cont, v_nreq, v_nreqout, v_rqout}
                    <= {rq[b], cont[b], nreq[b], c_nreq[m][b][0] ^ x_nreq[m][b], c_rq[m][b][0]};
                for (genvar i = 0; i < 2; i++) begin : half
                    assign p_acd[8*i +: 8] = biu.acd_oe[i] ? 8'hzz : win_b ? v_acd[8*i +: 8] : noise[8*i +: 8];
                end
                assign p_macd = drives ? 16'hzzzz : win_a ? v_macd : noise;
                assign p_ctl  = drives ? 3'bzzz : win_a ? v_ctl : noise[2:0];
                assign p_chk  = drives ? 2'bzz : win_a ? v_chk : noise[4:3];
                assign p_out  = k == 0 ? 1'bz : win_a ? v_out : noise[5];
                assign p_bchk = k == 0 ? 1'bz : win_a ? v_bchk : noise[6];
                assign p_nreq = k == 0 ? 1'bz : win_f ? v_nreqout : noise[7];
                assign p_rq   = k == 0 ? 1'bz : win_f ? v_rqout : noise[8];
                intel_43204 biu (
                    .clka(clk), .clkb, .init_n(!init), .acd(p_acd), .prq(win_b ? v_prq : noise[0]),
                    .ics(win_b ? v_ics : noise[1]), .icsout_n, .clrpuout(c_clr[m][b][k]),
                    .mmal_n(mmal_n[m]), .mmah_n(mmah_n[m]), .merl_n(win_a ? !v_merl : noise[2]),
                    .merlout_n, .macd(p_macd), .ctl(p_ctl), .chk(p_chk), .mbout(p_out),
                    .berl1_n(win_a ? !v_berl[0] : noise[3]), .berl2_n(win_a ? !v_berl[1] : noise[4]),
                    .berlout_n(p_berl_n), .bchk(p_bchk), .rq_n(win_f ? !v_rq : noise[5]),
                    .cont_n(win_f ? !v_cont : noise[6]), .nreq_n(win_f ? !v_nreq : noise[7]),
                    .nreqout(p_nreq), .rqout(p_rq));
                always @(biu.macd_out or biu.ctl_out or biu.chk_out or biu.bus_oe or biu.bchk_out)
                    edge_at(10, 0, "MACD, CTL, CHK, BCHK");
                always @(biu.mbout_core or merlout_n or p_berl_n or biu.mmal_core or biu.mmah_core)
                    edge_at(0, 1, "MBOUT, MERLOUT, BERLOUT, MMAL, MMAH");
                always @(biu.nreqout_core or biu.rqout_core) edge_at(20, 2, "NREQOUT, RQOUT");
                always @(biu.acd_oe or icsout_n or c_clr[m][b][k]) edge_at(30, 3, "ACD, ICSOUT, CLRPUOUT");
                always @(p_acd) if (biu.acd_oe == 2'b11) edge_at(30, 3, "ACD");
                assign c_low[m][b][k]  = biu.ics_low_core;
                assign q_acd[m][b][k]  = p_acd;
                assign q_oe[m][b][k]   = biu.acd_oe;
                assign q_low[m][b][k]  = !icsout_n;
                assign c_merl[m][b][k] = !merlout_n;
                assign c_berl[m][b][k] = !p_berl_n;
                assign c_macd[m][b][k] = p_macd;
                assign c_ctl[m][b][k]  = p_ctl;
                assign c_chk[m][b][k]  = p_chk;
                assign c_out[m][b][k]  = p_out;
                assign c_nreq[m][b][k] = p_nreq;
                assign c_rq[m][b][k]   = p_rq;
                assign c_bchk[m][b][k] = p_bchk;
`define BIU biu.u_core
`else
                intel_43204_core biu (
                    .clk, .init_i(init),
                    .acd_i(acd[m] | 16'(init && k == 0)), .prq_i(prq[m]), .ics_i(ics[m]),
                    .ics_low_next_o(c_low[m][b][k]), .acd_next_o(c_acd[m][b][k]),
                    .acd_oe_next_o(c_oe[m][b][k]), .clr_next_o(c_clr[m][b][k]),
                    .mmal_i(mmal[m]), .mmah_i(mmah[m]), .mmal_o(c_mmal[m][b][k]),
                    .mmah_o(c_mmah[m][b][k]), .merl_i(merl[m]), .merlout_o(c_merl[m][b][k]),
                    .macd_i(in_macd), .ctl_i(in_ctl), .chk_i(in_chk), .macd_o(c_macd[m][b][k]),
                    .ctl_o(c_ctl[m][b][k]), .chk_o(c_chk[m][b][k]), .mbout_o(c_out[m][b][k]),
                    .mbout_i(c_out[m][b][0]), .berl_i(berl2[b]), .berlout_o(c_berl[m][b][k]),
                    .bchk_o(c_bchk[m][b][k]), .bchk_i(c_bchk[m][b][0]), .nreq_i(nreq[b]),
                    .rq_i(rq[b]), .cont_i(cont[b]), .nreqout_o(c_nreq[m][b][k]),
                    .rqout_o(c_rq[m][b][k]), .nreqout_i(c_nreq[m][b][0] ^ x_nreq[m][b]),
                    .rqout_i(c_rq[m][b][0]), .master_o(c_master[m][b][k]), .init_o());
`define BIU biu
`endif
                assign c_log[m][b][k]   = {`BIU.u_regs.log_permanent, `BIU.u_regs.log_count, `BIU.log_last};
                assign c_phase[m][b][k] = `BIU.u_errors.phase;
                assign c_state[m][b][k] = {`BIU.disable_req, `BIU.bus_state, `BIU.dis_retry, `BIU.shadow, `BIU.married};
            end
        end
    end
    for (genvar c = 0; c < B; c++) begin : memory
        logic [19:0] slad_o, slad_in, init_slad;
        logic        oe, ras, we, dein, refresh, bchk;
        logic [1:0]  s;
        assign s = {r_sel[c], 1'(c)};
        // Good 256K RAMs, no buffer check, redundant bus. Module ID 40 + c.
        localparam logic [5:0] Id = 6'(40 + c);
        assign init_slad = d1 ? {1'b0, 2'b11, 1'b1, 1'b0, 6'd0, 1'b0, ^Id, Id, 1'b0} : 20'h00004;
`ifdef PADS
        // The parameters come over SLAD when DEIN is low in INIT, D1 first (43205, K54).
        wire  [15:0] p_macd;
        wire  [2:0]  p_ctl;
        wire  [1:0]  p_chk;
        wire         p_out, berlout_n, ras_n, we_n, dein_n, p_refresh;
        wire  [19:0] slad;
        logic [19:0] board_slad;
        logic        board_oe, dein_q;
        assign p_macd = p_out ? 16'hzzzz : init ? {5'b00000, 3'(c), 8'h00} : macd[s];
        assign p_ctl  = p_out ? 3'bzzz : init ? 3'b111 : ctl[s];
        assign p_chk  = p_out ? 2'bzz : init ? parity({5'b00000, 3'(c), 8'h00}, 3'b111) : chk[s];
        assign slad   = board_oe ? board_slad : 20'hzzzzz;
        intel_43205 mcu (
            .clka(clk), .clkb, .init_n(!init), .macd(p_macd), .ctl(p_ctl), .chk(p_chk),
            .mbout(p_out), .rq_n(!rq[s]), .cont_n(!cont[s]), .berl1_n(!berl2[s][0]),
            .berl2_n(!berl2[s][1]), .berlout_n, .bussel(r_sel[c]), .bchk(bchk),
            .bchkin_m(init ? 1'b1 : bchk), .slad, .ras_n, .we_n, .dein_n, .refresh(p_refresh),
            .abchk(1'b1));
        tb_joint_array board (.clk, .ras(!ras_n), .we(!we_n && !init), .dein(!dein_n),
                              .slad_oe(1'b1), .slad_out(slad), .slad_in, .save, .restore);
        always @(posedge clk) begin
            dein_q     <= !dein_n;
            board_oe   <= !dein_n;
            board_slad <= !init ? slad_in : dein_q ? 20'h00004
                        : {1'b0, 2'b11, 1'b1, 1'b0, 6'd0, 1'b0, ^Id, Id, 1'b0};
        end
        assign r_macd[c] = p_macd;
        assign r_ctl[c]  = p_ctl;
        assign r_chk[c]  = p_chk;
        assign r_out[c]  = p_out;
        assign r_berl[c] = !berlout_n;
`define MCU mcu.u_core
`else
        intel_43205_core mcu (
            .clk, .init_i(init), .init_d1_i(d1), .init_d2_i(d2),
            .macd_i(init ? {5'b00000, 3'(c), 8'h00} : macd[s]), .ctl_i(init ? 3'b111 : ctl[s]),
            .chk_i(init ? parity({5'b00000, 3'(c), 8'h00}, 3'b111) : chk[s]), .rq_i(rq_q[s]), .cont_i(cont_q[s]),
            .macd_o(r_macd[c]), .ctl_o(r_ctl[c]), .chk_o(r_chk[c]), .mbout_o(r_out[c]),
            .slad_i(params ? init_slad : oe ? slad_o : slad_in), .slad_o(slad_o), .slad_oe_o(oe),
            .ras_o(ras), .we_o(we), .dein_o(dein), .dein_next_o(), .refresh_o(refresh),
            .berl_i(berl2[s]), .berlout_o(r_berl[c]), .bussel_o(r_sel[c]), .bchk_o(bchk),
            .bchkin_i(init ? 1'b1 : bchk), .master_o(), .mbout_i(r_out[c]), .ras_i(ras),
            .we_i(we), .dein_i(dein), .refresh_i(refresh));
        tb_joint_array board (.clk, .ras, .we, .dein, .slad_oe(oe), .slad_out(slad_o), .slad_in,
                              .save, .restore);
`define MCU mcu
`endif
        assign r_log[c]   = {`MCU.u_regs.log_permanent, `MCU.u_regs.log_count, `MCU.log_last};
        assign r_state[c] = `MCU.bus_state;
        assign r_clear[c] = `MCU.u_refresh.clear_busy_o;
    end
    // The pads of the 43205 sample RQ and CONT at the falling edge.
    logic rq_q [B], cont_q [B];
    always @(negedge clk) for (int b = 0; b < B; b++) begin rq_q[b] <= rq[b]; cont_q[b] <= cont[b]; end

    // Checks in every clock
    int n_two_drivers = 0;
    logic watch = 0, faulty = 0;
    always @(posedge clk) if (!init && watch) begin
        for (int b = 0; b < B; b++) if (!faulty) check(drivers[b] <= 1, $sformatf("two drivers on bus %0d", b));
        for (int m = 0; m < M; m++) for (int b = 0; b < B; b++) begin
            check(c_state[m][b][0] == c_state[m][b][1] && c_low[m][b][0] == c_low[m][b][1]
                  && c_phase[m][b][0] == c_phase[m][b][1], "master and checker differ");
        end
        if (paired && !dead[1] && !dead[2])
            check(ics[1] == ics[2] && (acd[1] == acd[2] || cpu_prq[1] || cpu_drive[1] || !ics[1]), "the married modules differ");
    end

    // ------------------------------------------------------------- processors
    localparam int Shared = 24'h03_8000;   // counters
    logic run = 0, locks = 0, ipcs = 0;
    logic cmd [M], busy [M];
    logic [15:0] cmd_spec [M];
    logic [23:0] cmd_addr [M];
    int          cmd_len [M];
    logic [127:0] cmd_data [M], cmd_got [M];
    logic        cmd_err [M];
    int          n_acc [M], n_rmw [M], n_ipc_sent = 0, n_ipc_seen = 0, n_reg = 0, n_err = 0;
    int          added [16];
    logic        gdp_message [M];          // a message is waiting, as the processor sees it
    int          n_cancelled = 0, n_overlapped = 0;
    logic        wipe [M];                 // forget what has been written
    logic        save = 0, restore = 0;
    logic        due [M][2], sent [M][2];  // messages: local, global
    longint      longest = 0;
    logic        chatty = 0;               // many messages
    int          quiet_bus = -1;           // N-local accesses avoid this bus
    for (genvar p = 0; p < M; p++) begin : cpu
        logic [7:0] mine [int];
        task automatic step();
            @(posedge clk);
            #1;
        endtask
`ifdef GDP_BUS
        // The bus master of the 43202 and the bus monitor of the 43201 drive the pins. One
        // of their clocks goes from one falling edge of CLKA to the next. The cores without
        // pads put everything on the rising edge.
        logic g_clk;
`ifdef PADS
        assign g_clk = !clk;
`else
        assign g_clk = clk;
`endif
        localparam int MaxCode = 5;
        logic         g_valid = 0, g_ready, g_rsp, g_error, g_cancelled, g_cancel = 0, g_taken = 0, g_clear = 0;
        logic [15:0]  g_spec = 0;
        logic [23:0]  g_addr = 0;
        logic [79:0]  g_wdata = 0, g_rdata;
        always @(posedge clk) begin        // CLRPUOUT goes to CLR/ of the processor
            g_clear <= 0;
            for (int b = 0; b < B; b++) if (c_clr[seen_by(p)][b][0]) g_clear <= 1;
        end
        /* verilator lint_off PINCONNECTEMPTY */
        intel_43202_bus u_bus (
            .clk(g_clk), .rst_n(!init), .clear_i(g_clear), .req_valid_i(g_valid), .req_ready_o(g_ready),
            .req_other_i(g_spec[15]), .req_write_i(g_spec[14]), .req_rmw_i(g_spec[13]),
            .req_length_i(g_spec[12:10]), .req_modifier_i(g_spec[9:8]), .req_addr_i(g_addr),
            .req_data_i(g_wdata), .cancel_i(g_cancel), .rsp_valid_o(g_rsp), .rsp_error_o(g_error),
            .rsp_cancelled_o(g_cancelled), .rsp_data_o(g_rdata), .locked_o(),
            .acd_i(acd[seen_by(p)]), .acd_o(cpu_acd[p]), .acd_oe_o(cpu_drive[p]), .prq_o(cpu_prq[p]),
            .ics_i(ics[seen_by(p)]), .bout_mid_o());
        intel_43201_monitor u_monitor (
            .clk(g_clk), .rst_n(!init), .clear_i(g_clear), .acd_i(acd[seen_by(p)]), .prq_i(cpu_prq[p]),
            .ics_i(ics[seen_by(p)]), .ins_valid_o(), .ins_data_o(), .ins_bytes_o(), .ins_error_o(),
            .message_o(gdp_message[p]), .taken_i(g_taken));
        /* verilator lint_on PINCONNECTEMPTY */
        // Up to five accesses, each presented as soon as the one before is accepted
        logic [15:0]  l_spec [5];
        logic [23:0]  l_addr [5];
        logic [79:0]  l_data [5], l_got [5];
        logic         l_error [5], l_cancelled [5];
        task automatic run_list(input int n, input logic cancels);
            int asked, answered;
            longint t0;
            t0 = cycle;
            asked = 0; answered = 0;
            while (answered < n) begin
                logic took;
                g_valid = asked < n;
                g_cancel = cancels && $urandom_range(5) == 0;
                if (g_valid) begin
                    g_spec = l_spec[asked]; g_addr = l_addr[asked]; g_wdata = l_data[asked];
                end
                #33;
                took = g_valid && g_ready;
                if (g_rsp) begin
                    l_got[answered] = g_rdata;
                    l_error[answered] = g_error;
                    l_cancelled[answered] = g_cancelled;
                    if (g_cancelled) n_cancelled++;
                    if (cpu_prq[p] && !g_cancelled) n_overlapped++;
                    answered++;
                end
                if (took) asked++;
                @(posedge g_clk);
                #1;
                if (cycle - t0 > 20000) begin
                    $display("clock %0d: processor %0d never ends access %h to %h", cycle, p, l_spec[0], l_addr[0]);
                    $fatal(1, "TEST FAILED");
                end
            end
            g_valid = 0; g_cancel = 0;
        endtask
        task automatic access(input logic [15:0] spec, input logic [23:0] a, input int len,
                              input logic [127:0] d, output logic [127:0] got, output logic err);
            longint t0;
            t0 = cycle;
            check(len <= 10, "a length that a processor does not use");
            @(posedge g_clk);
            #1;
            if (spec[15] && !spec[14] && a == 24'h2) begin
                g_taken = 1; @(posedge g_clk); #1; g_taken = 0;
            end
            l_spec[0] = spec; l_addr[0] = a; l_data[0] = d[79:0];
            run_list(1, 0);
            got = 128'(l_got[0]);
            err = l_error[0];
            if (cycle - t0 > longest) longest = cycle - t0;
            if (show) $display("%0d: cpu %0d %h %h len %0d data %h err %b (%0d clocks)", cycle, p, spec, a, len, spec[14] ? d : got, err, cycle - t0);
            step();
        endtask
        // Private accesses without a pause, some of them cancelled
        task automatic burst();
            int n;
            n = $urandom_range(2, 5);
            for (int k = 0; k < n; k++) begin
                l_spec[k] = {1'b0, 1'($urandom), 1'b0, 3'($urandom_range(5)), 2'($urandom), 8'h00};
                l_addr[k] = {6'd0, 2'($urandom), 2'b00, 2'(p), 4'($urandom_range(3)), 8'($urandom)};
                l_data[k] = {16'($urandom), $urandom, $urandom};
            end
            @(posedge g_clk);
            #1;
            run_list(n, 1);
            for (int k = 0; k < n && !gone(p); k++) begin
                check(!l_error[k], $sformatf("bus error of processor %0d in a burst", p));
                n_acc[p]++;
                for (int i = 0; i < lens[l_spec[k][12:10]] && !l_cancelled[k]; i++) begin
                    int x;
                    x = int'(l_addr[k]) + i;
                    if (l_spec[k][14]) mine[x] = l_data[k][8*i +: 8];
                    else check(l_got[k][8*i +: 8] == (mine.exists(x) != 0 ? mine[x] : 8'h00),
                               $sformatf("processor %0d reads %h at %h in a burst", p, l_got[k][8*i +: 8], x));
                end
            end
            step();
        endtask
`else
        localparam int MaxCode = 6;
        assign gdp_message[p] = !ics[seen_by(p)];
        task automatic access(input logic [15:0] spec, input logic [23:0] a, input int len,
                              input logic [127:0] d, output logic [127:0] got, output logic err);
            longint t0;
            logic low;
            t0 = cycle;
            cpu_prq[p] = 1; cpu_drive[p] = 1;
            cpu_acd[p] = {spec[15:8], a[7:0]};
            step();
            cpu_prq[p] = 0;
            cpu_acd[p] = a[23:8];
            step();
            got = '1;
            for (int t = 0; t < (len + 1) / 2; t++) begin
                cpu_drive[p] = spec[14];
                cpu_acd[p] = t < 8 ? d[16*t +: 16] : 16'h0;
                #24;
                while (!ics[seen_by(p)]) begin
                    step(); #24;
                    if (cycle - t0 > 6000) begin
                        $display("clock %0d: processor %0d never ends access %h to %h", cycle, p, spec, a);
                        $fatal(1, "TEST FAILED");
                    end
                end
                if (t < 8) got[16*t +: 16] = acd[seen_by(p)];
                step();
            end
            cpu_drive[p] = 0;
            #24 err = ics[seen_by(p)];
            if (cycle - t0 > longest) longest = cycle - t0;
            if (show) $display("%0d: cpu %0d %h %h len %0d data %h err %b (%0d clocks)", cycle, p, spec, a, len, spec[14] ? d : got, err, cycle - t0);
            step();
        endtask
`endif
        // Checked accesses to memory of this processor
        int lens [7] = '{1, 2, 4, 6, 8, 10, 16};
        task automatic private_access();
            logic [23:0] a;
            logic [15:0] s;
            logic [127:0] d, g;
            logic err, wr;
            int c;
            c = $urandom_range(MaxCode);
            a = {6'd0, 2'($urandom), 2'b00, 2'(p), 4'($urandom_range(3)), 8'($urandom)};
            if ($urandom_range(1) == 0) a[5:0] = 6'd63 - 6'($urandom_range(15));
            wr = $urandom_range(1) == 0;
            d = {$urandom, $urandom, $urandom, $urandom};
            s = {1'b0, wr, 1'b0, 3'(c), 2'($urandom), 8'h00};
            access(s, a, lens[c], d, g, err);
            n_acc[p]++;
            if (gone(p)) return;
            check(!err, $sformatf("bus error of processor %0d at %h", p, a));
            if (err) begin n_err++; return; end
            for (int i = 0; i < lens[c]; i++) begin
                int n;
                n = int'(a) + i;
                if (wr) mine[n] = d[8*i +: 8];
                else check(g[8*i +: 8] == (mine.exists(n) != 0 ? mine[n] : 8'h00),
                           $sformatf("processor %0d reads %h at %h, expected %h", p, g[8*i +: 8], n,
                                     mine.exists(n) != 0 ? mine[n] : 8'h00));
            end
        endtask
        // Add to a counter that all processors share, sometimes over two buses.
        task automatic count_up();
            logic [127:0] g, d;
            logic err;
            int n, v;
            logic [23:0] a;
            n = $urandom_range(7);
            v = $urandom_range(1000);
            a = 24'(Shared + 64 * n + (n[0] ? 62 : 8));
            access(16'h2800, a, 4, '0, g, err);
            if (gone(p)) return;
            check(!err, "bus error for a locked read");
            if (err) return;
            repeat ($urandom_range(3)) step();
            d = '0;
            d[31:0] = g[31:0] + v;
            access(16'h6800, a, 4, d, g, err);
            if (gone(p)) return;
            check(!err, "bus error for a locked write");
            added[n] += v;
            n_rmw[p]++;
        endtask
        task automatic send_message();
            int q;
            logic [127:0] g;
            logic err, all;
            all = $urandom_range(3) == 0;
            q = $urandom_range(M - 1);
            if (gone(q) || (paired && q == 2)) return;
            for (int k = 0; k < M; k++) if (all || k == q) begin due[k][all] = 1; sent[k][all] = 1; end
            access(16'hC300, 24'h2, 1, all ? 128'd0 : 128'(init_acd(q) >> 8), g, err);
            if (!gone(p)) check(!err, "bus error for a message");
            n_ipc_sent++;
        endtask
        task automatic take_message();
            logic [127:0] g;
            logic err;
            access(16'h8700, 24'h2, 2, '0, g, err);
            if (gone(p)) return;
            check(!err, "bus error for the message register");
            // Bit 2 follows a permanent error. A married pair has the processor ID of the first.
            for (int i = 0; i < 2; i++) if (g[i]) begin
                check(sent[p][i], "a message that nobody sent");
                n_ipc_seen++;
            end
            if (g[2]) ;
            else if (g[1]) due[p][1] = 0;
            else if (g[0]) due[p][0] = 0;
        endtask
        // Registers of all BIUs and memory modules
        task automatic read_register();
            logic [127:0] g;
            logic err;
            int b, node;
            b = $urandom_range(B - 1);
            if (b == quiet_bus) return;
            node = $urandom_range(M);
            if (node < M && (dead[node] || (paired && node > 0))) return;
            access(16'h8700, {3'b111, 6'd0, 5'h02, 3'(b), node == M ? 6'(40 + b) : 6'(5 + 9 * node), 1'b0}, 2, '0, g, err);
            if (gone(p) || b == quiet_bus) return;
            check(!err && g[5:0] == (node == M ? 6'(40 + b) : 6'(5 + 9 * node)) && g[10:8] == 3'(b),
                  $sformatf("device ID %h of node %0d on bus %0d", g[15:0], node, b));
            n_reg++;
        endtask
        initial begin
            busy[p] = 0;
`ifndef GDP_BUS
            cpu_prq[p] = 0; cpu_drive[p] = 0;
`endif
            #1;
            forever begin
                if (wipe[p]) begin mine.delete(); wipe[p] = 0; end
                if (cmd[p]) begin
                    access(cmd_spec[p], cmd_addr[p], cmd_len[p], cmd_data[p], cmd_got[p], cmd_err[p]);
                    cmd[p] = 0;
                end else if (run && !gone(p) && !(paired && p == 2)) begin
                    int k;
                    busy[p] = 1;
                    k = $urandom_range(99);
                    #24;
                    if (ipcs && gdp_message[p]) begin step(); take_message(); end
                    else begin
                        step();
                        if (chatty && $urandom_range(1) == 0) send_message();
`ifdef GDP_BUS
                        else if (k < 30) burst();
`endif
                        else if (k < 60) private_access();
                        else if (k < 75 && locks) count_up();
                        else if (k < 82 && ipcs) send_message();
                        else if (k < 90) read_register();
                        else repeat ($urandom_range(20)) step();
                    end
                    busy[p] = 0;
                end else step();
            end
        end
    end

    // -------------------------------------------------------------- the test
    // With +show: every new report in the system
    logic [16:0] shown;
    always @(posedge clk) if (show && watch && c_log[0][1][0][15:0] != shown[15:0]) begin
        shown = {1'b1, c_log[0][1][0]};
        $display("%0d: report type %0d bus %0d node %0d%s", cycle, shown[12:9], shown[8:6], shown[5:0], shown[15] ? " permanent" : "");
    end
    task automatic tick(input int n);
        repeat (n) @(posedge clk);
        #2;
    endtask
    task automatic cpu_access(input int p, input logic [15:0] spec, input logic [23:0] a,
                              input int len, input logic [127:0] d);
        cmd_spec[p] = spec; cmd_addr[p] = a; cmd_len[p] = len; cmd_data[p] = d;
        cmd[p] = 1;
        while (cmd[p]) tick(1);
    endtask
    task automatic reg_write(input int p, input int node, input int b, input int r, input logic [15:0] v);
        cpu_access(p, 16'hC700, {3'b111, 6'd0, 5'(r), 3'(b), 6'(node), 1'b0}, 2, 128'(v));
        check(!cmd_err[p], $sformatf("writing register %h of node %0d on bus %0d", r, node, b));
    endtask
    task automatic reg_read(input int p, input int node, input int b, input int r, output logic [15:0] v);
        cpu_access(p, 16'h8700, {3'b111, 6'd0, 5'(r), 3'(b), 6'(node), 1'b0}, 2, '0);
        check(!cmd_err[p], $sformatf("reading register %h of node %0d on bus %0d", r, node, b));
        v = cmd_got[p][15:0];
    endtask
    localparam int My = 63;                // my-BIU

    logic cleared = 0;
    task automatic start_up();
        watch = 0;
        init = 1;
        for (int m = 0; m < M; m++) begin
            dead[m] = 0;
            wipe[m] = 0;
            for (int i = 0; i < 2; i++) begin due[m][i] = 0; sent[m][i] = 0; end
        end
        paired = 0;
        sticky = 0;
        tick(40);
        params = 1; d1 = 1; tick(1);
        d1 = 0; d2 = 1; tick(1);
        d2 = 0; tick(1);
        params = 0; init = 0;
        tick(3);
        // Every processor sets up its own BIUs, then the first one the memory.
        for (int m = 0; m < M; m++) for (int b = 0; b < B; b++) begin
            reg_write(m, My, b, 'h0D, 16'h0003);
            reg_write(m, My, b, 'h09, 16'h0300);
            reg_write(m, My, b, 'h06, 16'h0028);  // requests on; both normal ranges
        end
        for (int c = 0; c < B; c++) begin
            reg_write(0, 40 + c, c, 'h07, 16'h0020);
            reg_write(0, 40 + c, c, 'h09, {2{2'(c), 6'd0}});
            if (!cleared) reg_write(0, 40 + c, c, 'h18, 16'h0000);
        end
        if (!cleared) begin
            tick(20);
            while (r_clear[0] || r_clear[1] || r_clear[2] || r_clear[3]) tick(1);
            cleared = 1;
            tick(100);
            save = 1; tick(1); save = 0;
        end
        for (int c = 0; c < B; c++) begin
            reg_write(0, 40 + c, c, 'h06, 16'h0180);
            reg_write(0, 40 + c, c, 'h07, 16'h0000);
        end
        watch = 1;
    endtask

    task automatic settle();
        run = 0;
        for (int i = 0; i < 3000; i++) begin
            logic any;
            any = 0;
            for (int m = 0; m < M; m++) any |= busy[m];
            for (int m = 0; m < M; m++) for (int b = 0; b < B; b++) any |= c_phase[m][b][0] != 0;
            if (!any) break;
            tick(1);
        end
        for (int m = 0; m < M; m++) check(!busy[m], "a processor hangs");
        tick(20);
    endtask
    task automatic work(input int clocks);
        run = 1;
        tick(clocks);
        settle();
        // Unread messages
        if (ipcs) for (int m = 0; m < M; m++) if (!gone(m) && !(paired && m == 2)) begin
            for (int k = 0; k < 4; k++) if (!ics[seen_by(m)]) begin
                #13 check(gdp_message[m], "a message on ICS that the processor has not noticed");
                cpu_access(m, 16'h8700, 24'h2, 2, '0);
                if (cmd_got[m][2]) ;
                else if (cmd_got[m][1]) due[m][1] = 0;
                else if (cmd_got[m][0]) due[m][0] = 0;
                tick(5);
            end
            #13 check(!gdp_message[m], "a message noticed but not there");
            check(ics[seen_by(m)] && !due[m][0] && !due[m][1], $sformatf("a message for processor %0d is lost", m));
        end
    endtask
    task automatic check_counters();
        for (int n = 0; n < 8; n++) begin
            cpu_access(0, 16'h0800, 24'(Shared + 64 * n + (n[0] ? 62 : 8)), 4, '0);
            check(!cmd_err[0] && cmd_got[0][31:0] == added[n], $sformatf("counter %0d: %0d, expected %0d", n, cmd_got[0][31:0], added[n]));
        end
    endtask

    // ---------------------------------------------------------------- faults
    int n_type [16];
    logic sticky = 0;
    task automatic until_quiet();
        for (int i = 0; i < 4000; i++) begin
            logic any;
            any = 0;
            for (int m = 0; m < M; m++) for (int b = 0; b < B; b++) any |= c_phase[m][b][0] != 0;
            if (!any) break;
            tick(1);
        end
        tick(1);
    endtask
    // Every log in the system names the same report.
    task automatic check_logs(input int t, input int b, input int node, input logic permanent);
        logic [15:0] w;
        w = c_log[0][quiet_bus == 0 ? 1 : 0][0];
        n_type[w[12:9]]++;
        check(int'(w[12:9]) == t, $sformatf("report type %0d, expected %0d", w[12:9], t));
        if (b >= 0) check(int'(w[8:6]) == b, $sformatf("bus %0d in the report, expected %0d", w[8:6], b));
        if (node >= 0) check(int'(w[5:0]) == node, $sformatf("node %0d in the report, expected %0d", w[5:0], node));
        // The bit stays until an Interchange command (K15).
        if (t == 3) sticky = 0;
        check(w[15] == (permanent || sticky), $sformatf("permanent bit %b", w[15]));
        if (permanent && t != 3) sticky = 1;
        for (int m = 0; m < M; m++) for (int k = 0; k < B; k++) if (!dead[m] && k != quiet_bus)
            check(c_log[m][k][0][12:0] == w[12:0] && c_log[m][k][1][12:0] == w[12:0], $sformatf("log of module %0d bus %0d: %h, not %h", m, k, c_log[m][k][0], w));
        for (int c = 0; c < B; c++) check(r_log[c][12:0] == w[12:0], $sformatf("log of memory %0d: %h, not %h", c, r_log[c], w));
    endtask
    task automatic transient(input int kind);
        int b, m, bit_no;
        run = 1;
        tick($urandom_range(50, 400));
        b = $urandom_range(B - 1);
        while (b == quiet_bus) b = $urandom_range(B - 1);
        m = 0;
        bit_no = $urandom_range(15);
        case (kind)
            0: begin                       // a wire of the bus
                while (drivers[b] == 0) tick(1);
                x_macd[b] = 16'(1 << bit_no); tick(1); x_macd[b] = 0;
            end
            1: begin                       // the output of one module
                logic any;
                any = 0;
                while (!any) begin
                    tick(1);
                    for (int k = 0; k < M; k++) if (c_out[k][b][0]) begin any = 1; m = k; end
                end
                x_out[m][b] = 16'(1 << bit_no); tick(1); x_out[m][b] = 0;
            end
            2: begin                       // a request that is not one
                m = $urandom_range(M - 1);
                while (dead[m]) m = $urandom_range(M - 1);
                x_nreq[m][b] = 1; tick(1); x_nreq[m][b] = 0;
            end
            default: begin                 // noise that looks like the start of a report
                x_berl[b] = 1; tick(1); x_berl[b] = 0;
            end
        endcase
        tick(100);
        until_quiet();
        check_logs(kind == 0 ? 8 : kind == 3 ? 15 : 9, b, kind == 1 || kind == 2 ? 5 + 9 * m : -1, 0);
    endtask

    // Cases that random traffic seldom or never meets
    task automatic one_byte(input int p, input logic wr, input logic [23:0] a, input logic [7:0] v, output logic [7:0] g);
        cpu_access(p, wr ? 16'hC300 : 16'h8300, a, 1, 128'(v));
        check(!cmd_err[p], "one byte of a register");
        g = cmd_got[p][7:0];
    endtask
    // The log stays as it is.
    task automatic no_report(input logic [15:0] log0, input string what);
        tick(300);
        until_quiet();
        check(c_log[0][quiet_bus == 0 ? 1 : 0][0] == log0, what);
    endtask
    function automatic logic [15:0] log_now();
        return c_log[0][quiet_bus == 0 ? 1 : 0][0];
    endfunction
    task automatic special_cases();
        logic [15:0] g, v;
        logic [7:0] h, unused;
        logic [23:0] a;
        logic [15:0] log0;
        int b, b2, m, p;
        settle();
        // Nobody has this ID, though all but the top bit match: the request times out.
        for (int i = 0; i < 6; i++) begin
            b = i % B; p = i % M; m = $urandom_range(M - 1);
            reg_read(p, 5 + 9 * m + 32, b, 'h0B, g);
            reg_read(p, My, b, 'h07, g);
            check(g[6], "bad access flag after a timeout");
            reg_write(p, My, b, 'h07, 16'h0000);
        end
        // Bytes of a register, over the bus and in the own module
        for (int i = 0; i < 24; i++) begin
            b = $urandom_range(B - 1); p = $urandom_range(M - 1); m = $urandom_range(M - 1);
            v = 16'($urandom);
            a = {3'b111, 6'd0, 5'h0B, 3'(b), 6'(5 + 9 * m), 1'b0};
            reg_write(p, 5 + 9 * m, b, 'h0B, v);
            h = 8'($urandom);
            one_byte(p, 1, a | 24'(i % 2), h, unused);
            reg_read(p, 5 + 9 * m, b, 'h0B, g);
            check(g == (i % 2 == 1 ? {h, v[7:0]} : {v[15:8], h}), "word and byte written to a register");
            one_byte((p + 1) % M, 0, a, 0, h);
            check(h == g[7:0], "low byte of a register");
            one_byte((p + 1) % M, 0, a | 24'd1, 0, h);
            check(h == g[15:8], "high byte of a register");
        end
        // A read that follows a write of another module on the bus gets the new value.
        for (int i = 0; i < 40; i++) begin
            longint t_write, t_read;
            b = i % B;
            v = 16'($urandom);
            a = {3'b111, 6'd0, 5'h0B, 3'(b), 6'd23, 1'b0};
            t_write = 0; t_read = 0;
            cmd_spec[0] = 16'hC700; cmd_addr[0] = a; cmd_len[0] = 2; cmd_data[0] = 128'(v);
            cmd_spec[1] = 16'h8700; cmd_addr[1] = a; cmd_len[1] = 2;
            cmd[0] = 1;
            repeat ($urandom_range(6)) tick(1);
            cmd[1] = 1;
            while (cmd[0] || cmd[1]) begin
                #13;
                if (t_write == 0 && drivers[b] != 0 && {macd[b][15:12], macd[b][7:5]} == 7'b0101_111) t_write = cycle;
                if (t_read == 0 && drivers[b] != 0 && {macd[b][15:12], macd[b][7:5]} == 7'b0100_111) t_read = cycle;
                tick(1);
            end
            if (t_read > t_write) begin
                n_behind++;
                check(cmd_got[1][15:0] == v, "a register read right behind a write");
            end
        end
        check(n_behind > 5, "reads behind a write");
        // A Test Report command for the other role of a married pair
        log0 = log_now();
        reg_write(0, 14, 1, 'h1C, 16'h0002);
        no_report(log0, "Test Report for another role");
        // Many messages: they follow each other at the shortest distance.
        chatty = 1;
        work(4000);
        chatty = 0;
        // The last word of a reply and the only one of a message
        run = 1;
        for (int i = 0; i < 24; i++) begin
            b = i % 3 == 0 ? 0 : $urandom_range(B - 1);
            #13;
            while (!(drivers[b] != 0 && ctl[b] == (i % 3 == 0 ? 3'b100 : 3'b010))) begin tick(1); #13; end
            x_macd[b] = 16'(1 << $urandom_range(15)); tick(1); x_macd[b] = 0;
            tick(100);
            until_quiet();
            check_logs(8, b, -1, 0);
            // A message cut off is sent again.
            if (i % 3 == 0) begin settle(); work(1); run = 1; end
        end
        // Errors of the same type on different buses do not make one permanent.
        for (int i = 0; i < 6; i++) begin
            b = $urandom_range(B - 1); b2 = (b + $urandom_range(1, B - 1)) % B;
            #13;
            while (drivers[b] == 0) begin tick(1); #13; end
            x_macd[b] = 16'h0010; tick(1); x_macd[b] = 0;
            while (c_phase[0][b2][0] != 3) tick(1);
            #13;
            while (drivers[b2] == 0 && c_phase[0][b2][0] == 3) begin tick(1); #13; end
            if (c_phase[0][b2][0] == 3) begin
                n_window++;
                x_macd[b2] = 16'h0010; tick(1); x_macd[b2] = 0;
                tick(100);
                b = b2;
            end
            until_quiet();
            check_logs(8, b, -1, 0);
        end
        check(n_window > 0, "two errors within the window");
        // One copy of a report line stays 0 or 1: the other one is enough (43205, K39).
        for (int i = 0; i < 16; i++) begin
            b = $urandom_range(B - 1);
            b2 = $urandom_range(1);
            if (i % 2 == 0) b_low[b][b2] = 1; else b_high[b][b2] = 1;
            run = 1;
            tick($urandom_range(20, 200));
            #13;
            while (drivers[b] == 0) begin tick(1); #13; end
            x_macd[b] = 16'h0010; tick(1); x_macd[b] = 0;
            tick(100);
            until_quiet();
            check_logs(8, b, -1, 0);
            b_low[b] = 0; b_high[b] = 0;
        end
        work(1000);
        check_counters();
    endtask
    int n_window = 0, n_behind = 0;

    task automatic command(input int p, input int node, input int b, input int r, input int t, input logic [15:0] v);
        logic [15:0] g;
        if (r == 'h1B) reg_read(p, node, b, r, g); else reg_write(p, node, b, r, v);
        tick(80);
        until_quiet();
        check_logs(t, b, node, r == 'h1D);
    endtask
    task automatic bus_states(input logic [3:0] own, input logic [3:0] partner, input int b);
        for (int m = 0; m < M; m++) if (!dead[m]) for (int k = 0; k < B; k++)
            check(c_state[m][k][0][6:3] == (k == b ? own : k == (b ^ 2) ? partner : 4'b0101),
                  $sformatf("bus state %b of module %0d bus %0d", c_state[m][k][0][6:3], m, k));
        for (int c = 0; c < B; c++) check(r_sel[c] == (c[1] ^ (c == b)), $sformatf("bus of memory %0d", c));
    endtask
    task automatic commands();
        int b;
        logic [15:0] g;
        settle();
        for (int k = 0; k < B; k++) begin
            command(0, 14, k, 'h1B, 10, 0);          // Test Detection
            command(0, 14, k, 'h1C, 4, 16'h0001);    // Test Report, master
            command(0, 23, k, 'h1C, 4, 16'h0000);    // and checker
        end
        reg_write(1, My, 2, 'h0B, 16'hA5C3);         // the test data comes back
        reg_read(0, 14, 2, 'h1B, g);
        check(g == 16'hA5C3, "test detection data");
        tick(80);
        until_quiet();
        b = $urandom_range(B - 1);
        command(0, 14, b, 'h1E, 1, 0);               // Detach
        bus_states(4'b1100, 4'b0011, b);
        quiet_bus = b;
        work(3000);
        // Attach goes to the partner bus.
        command(0, 14, b ^ 2, 'h1F, 2, 0);
        quiet_bus = -1;
        for (int m = 0; m < M; m++) begin
            reg_read(m, My, b, 'h07, g);
            check(g[6], "the bad access flag shows the detached bus");
            reg_write(m, My, b, 'h07, 16'h0000);
        end
        bus_states(4'b0101, 4'b0101, -1);
        work(2000);
        command(0, 14, b, 'h1D, 3, 0);               // Interchange: every bus takes the other half
        for (int c = 0; c < B; c++) check(r_sel[c] == !c[1], "bus of a memory module after an interchange");
        quiet_bus = 9;
        tick(400);
        cpu_access(0, 16'h0800, 24'(Shared + 8), 4, '0);
        check(!cmd_err[0] && cmd_got[0][31:0] == added[0], "memory after an interchange");
        command(0, 14, b, 'h1D, 3, 0);
        quiet_bus = -1;
        bus_states(4'b0101, 4'b0101, -1);
        // Clear PU reaches both chips of the module.
        saw_clr = 0;
        reg_write(0, 14, 0, 'h18, 0);
        tick(10);
`ifdef PADS
        check(saw_clr == 2'b01, "Clear PU");  // the checker drives no pin
`else
        check(saw_clr == 2'b11, "Clear PU");
`endif
    endtask
    logic [1:0] saw_clr;
    always @(posedge clk) saw_clr <= saw_clr | {c_clr[1][0][1], c_clr[1][0][0]};

    task automatic bus_failure(input int b);
        run = 1;
        tick(500);
        quiet_bus = b;
        x_macd[b] = 16'(1 << $urandom_range(15));
        tick(500);
        until_quiet();
        check_logs(8, b, -1, 1);
        bus_states(4'b1100, 4'b0011, b);
        // Errors on the bus given up stay there (p.8-7).
        begin
            logic [15:0] log0;
            log0 = log_now();
            x_nreq[0][b] = 1; tick(1); x_nreq[0][b] = 0;
            no_report(log0, "a report from the bus given up");
        end
        work(5000);
        for (int i = 0; i < 4; i++) transient(i);
        work(1000);
        check_counters();
        settle();
        x_macd[b] = 0;
        quiet_bus = -1;
        start_up();
    endtask

    task automatic module_failure(input int m);
        int b;
        // A lock has no timeout (p.5-10), so the module must not die with one.
        locks = 0;
        work(500);
        run = 1;
        tick($urandom_range(100, 400));
        b = $urandom_range(B - 1);
        while (!c_out[m][b][0]) tick(1);
        dead[m] = 1;
        quiet_bus = b;
        x_nreq[m][b] = 1;                  // the pin is stuck
        tick(500);
        // Its requests go on for ever; the bus is given up as well.
        until_quiet();
        for (int k = 0; k < B; k++) check(c_state[m][k][0][7:3] == 5'b10000, "state of a dead module");
        x_nreq[m][b] = 0;
        for (int i = 0; i < 20 && busy[m]; i++) tick(100);
        check(!busy[m], "the processor of a dead module hangs");
        tick(1000);
        until_quiet();
        ipcs = 0;
        locks = 1;
        work(4000);
        ipcs = 1;
        check_counters();
        // The dead module ignores its own report line and reports nothing but type 7 (p.8-7).
        begin
            logic [15:0] log0;
            log0 = log_now();
            x_merl[m] = 1; tick(1); x_merl[m] = 0;
            no_report(log0, "a report from the MERL line of a dead module");
            sticky = 1;
            x_nreq[m][(b + 1) % B] = 1; tick(1); x_nreq[m][(b + 1) % B] = 0;
            tick(100);
            until_quiet();
            check_logs(7, (b + 1) % B, 5 + 9 * m, 0);
        end
        quiet_bus = -1;
        // What the module left unfinished stays locked with bad check bits (p.9-4), and a
        // read of it would take the memory module out. So the memory starts anew.
        settle();
        restore = 1; tick(1); restore = 0;
        for (int p = 0; p < M; p++) wipe[p] = 1;
        for (int n = 0; n < 16; n++) added[n] = 0;
        tick(3);
        start_up();
    endtask

    task automatic married_pair(input int victim);
        settle();
        for (int b = 0; b < B; b++) begin
            for (int m = 1; m < 3; m++) begin
                reg_write(0, 5 + 9 * m, b, 'h04, 16'd14);
                reg_write(0, 5 + 9 * m, b, 'h0A, 16'h004E);
                reg_write(0, 5 + 9 * m, b, 'h05, 16'(5 + 9 * (3 - m)));
            end
            reg_write(0, 14, b, 'h06, 16'h0029);
            reg_write(0, 23, b, 'h06, 16'h002B);
        end
        paired = 1;
        work(6000);
        for (int i = 0; i < 6; i++) transient(i % 4);
        check(n_turns[1] > 50 && n_turns[2] > 50, "both modules of the pair take turns");
        // One of them dies. The processor does not notice.
        run = 1;
        tick($urandom_range(200, 300));
        while (!c_out[victim][1][0]) tick(1);
        dead[victim] = 1;
        x_out[victim][1] = 16'h0100;
        // A repeat needs a turn of the victim within the window.
        for (int i = 0; i < 100 && c_state[3 - victim][1][0][0]; i++) tick(100);
        until_quiet();
        check_logs(9, 1, 5 + 9 * victim, 1);
        for (int k = 0; k < B; k++) check(!c_state[3 - victim][k][0][0], "the survivor is single");
        work(5000);
        check_counters();
    endtask
    int n_turns [M];
    always @(posedge clk) if (paired) for (int m = 1; m < M; m++) if (c_out[m][0][0]) n_turns[m]++;

    initial begin
        show = $test$plusargs("show") != 0;
        for (int b = 0; b < B; b++) begin x_macd[b] = 0; x_chk[b] = 0; x_berl[b] = 0; b_low[b] = 0; b_high[b] = 0; end
        for (int m = 0; m < M; m++) begin
            x_merl[m] = 0;
            cmd[m] = 0; dead[m] = 0; n_acc[m] = 0; n_rmw[m] = 0; n_turns[m] = 0;
            for (int b = 0; b < B; b++) begin x_out[m][b] = 0; x_nreq[m][b] = 0; end
        end
        start_up();
        $display("clock %0d: set up", cycle);
        for (int c = 0; c < B; c++) check(r_state[c] == 4'b0101, "bus state of a memory module");
        work(1000);
        $display("clock %0d: private memory", cycle);
        locks = 1;
        work(20000);
        check_counters();
        $display("clock %0d: read-modify-write", cycle);
        ipcs = 1;
        work(20000);
        check_counters();
        $display("clock %0d: messages", cycle);
        // Faults that go away
        for (int i = 0; i < 16; i++) begin transient(i % 4); end
        work(3000);
        check_counters();
        $display("clock %0d: transient faults", cycle);
        special_cases();
        $display("clock %0d: special cases", cycle);
        commands();
        $display("clock %0d: commands", cycle);
        bus_failure($urandom_range(3));
        $display("clock %0d: bus failures", cycle);
        module_failure($urandom_range(1, 2));
        $display("clock %0d: module failure", cycle);
        married_pair($urandom_range(1, 2));
        $display("clock %0d: married pair", cycle);
`ifdef PADS
        for (int i = 0; i < 4; i++) check(n_edges[i] > 1000, "outputs of every group");
`endif
        for (int i = 0; i < 16; i++) if (n_type[i] > 0) $write("type %0d: %0d  ", i, n_type[i]);
        $display("");
        $display("Accesses %0d/%0d/%0d, RMW %0d/%0d/%0d, messages sent %0d and seen %0d, registers %0d, longest access %0d clocks",
            n_acc[0], n_acc[1], n_acc[2], n_rmw[0], n_rmw[1], n_rmw[2], n_ipc_sent, n_ipc_seen, n_reg, longest);
`ifdef GDP_BUS
        check(n_cancelled > 100 && n_overlapped > 500, "cancelled and overlapped accesses");
        $display("Processor bus blocks of the 43201 and 43202: overlapped %0d, cancelled %0d", n_overlapped, n_cancelled);
`endif
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end
endmodule
