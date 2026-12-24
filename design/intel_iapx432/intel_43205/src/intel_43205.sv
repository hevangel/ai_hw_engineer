// iAPX 43205 Memory Control Unit with the documented pads.
// Sources: 210963-001 Tables 2, Figures 9 and 11, and the waveforms on pp.27 to 30;
// 172487-001 pp.5-6, 5-7, 5-21, D-4. K numbers refer to the ledger in ../spec/spec.md.
//
// Each pin uses its documented clock edge. The core runs on the rising edge of CLKA.
//   Sampled at CLKA rise: MACD, CTL, CHK, MBOUT, BERL, BCHKIN/M, INIT
//   Sampled at CLKA fall: RQ, CONT, SLAD
//   Change after CLKB rise: MACD, CTL, CHK, BCHK
//   Change after CLKA rise: BERLOUT, MBOUT, BUSSEL
//   Change after CLKA fall: SLAD, RAS, WE, DEIN, REFRESH
//
// The VCC, VSS and NC pads have no port. CLKB must lag CLKA by a quarter period.
module intel_43205 (
    input  logic        clka,
    input  logic        clkb,
    input  logic        init_n,

    // Memory bus
    inout  wire  [15:0] macd,
    inout  wire  [2:0]  ctl,
    inout  wire  [1:0]  chk,
    inout  wire         mbout,
    input  logic        rq_n,
    input  logic        cont_n,
    input  logic        berl1_n,
    input  logic        berl2_n,
    output logic        berlout_n,
    output logic        bussel,
    output logic        bchk,
    input  logic        bchkin_m,

    // Storage array. A checker leaves the strobes to its master.
    inout  wire  [19:0] slad,
    inout  wire         ras_n,
    inout  wire         we_n,
    inout  wire         dein_n,
    inout  wire         refresh,
    input  logic        abchk
);

    logic        init, master;             // master is the role, taken from BCHKIN/M in INIT
    assign init = !init_n;

    // ----------------------------------------------------- memory bus pins
    logic        rq_fall, cont_fall;
    always_ff @(negedge clka) begin
        rq_fall   <= !rq_n;
        cont_fall <= !cont_n;
    end

    logic [15:0] macd_core, macd_out;
    logic [2:0]  ctl_core, ctl_out;
    logic [1:0]  chk_core, chk_out;
    logic        mbout_core, bus_oe, bchk_core, berlout_core;
    always_ff @(posedge clkb) begin
        macd_out <= macd_core;
        ctl_out  <= ctl_core;
        chk_out  <= chk_core;
        bus_oe   <= mbout_core && master;
        bchk     <= bchk_core;
    end
    assign macd      = bus_oe ? macd_out : 16'hzzzz;
    assign ctl       = bus_oe ? ctl_out : 3'bzzz;
    assign chk       = bus_oe ? chk_out : 2'bzz;
    assign mbout     = master ? mbout_core : 1'bz;
    assign berlout_n = !berlout_core;

    // -------------------------------------------------- storage array pins
    // ASSUMPTION: K55. The array puts the first half of a word on SLAD after the first
    // rising edge of CLKA at which DEIN is low, and the second half one clock later.
    logic [19:0] slad_core, slad_out, slad_fall;
    logic        slad_oe_core, slad_oe, ras_core, we_core, dein_core, dein_next, refresh_core;
    logic        ras_out, we_out, dein_out, refresh_out, param_next;
    always_ff @(negedge clka) begin
        slad_out    <= slad_core;
        slad_oe     <= slad_oe_core && master;
        slad_fall   <= slad;
        ras_out     <= ras_core;
        we_out      <= we_core;
        dein_out    <= dein_next || param_next;
        refresh_out <= refresh_core;
    end
    assign slad    = slad_oe ? slad_out : 20'hzzzzz;
    assign ras_n   = master ? !ras_out : 1'bz;
    assign we_n    = master ? !we_out : 1'bz;
    assign dein_n  = master ? !dein_out : 1'bz;
    assign refresh = master ? refresh_out : 1'bz;

    // ASSUMPTION: K54. The manuals do not say how the board tells the parameter phases
    // D1 and D2 apart. During INIT the MCU reads them as it reads a word from the array:
    // DEIN low for two clocks, D1 first. It does so every 16 clocks, so that the shortest
    // INIT (40 clocks) has a pair after the storage controller has come to rest. Master
    // and checker both take the phases from the DEIN pin.
    logic [3:0]  param_count;
    logic        dein_pin, dein_pin_q, init_q, init_qq;
    always_ff @(posedge clka) begin
        param_count <= init ? param_count + 4'd1 : 4'd0;
        dein_pin    <= !dein_n;
        dein_pin_q  <= dein_pin;
        init_q      <= init;
        init_qq     <= init_q;
    end
    // Only a cycle that the chip wakes up in at power-on can still run at count 14.
    assign param_next = init && param_count >= 4'd14 && !ras_core && !slad_oe_core;

    // INIT can end within a pair. That pulse on DEIN is not a storage cycle to compare.
    logic        dein_check;
    assign dein_check = dein_pin && !init_qq;

    intel_43205_core u_core (
        .clk(clka), .init_i(init), .init_d1_i(init && dein_pin && !dein_pin_q),
        .init_d2_i(init && dein_pin && dein_pin_q), .macd_i(macd), .ctl_i(ctl), .chk_i(chk),
        .rq_i(rq_fall), .cont_i(cont_fall), .macd_o(macd_core), .ctl_o(ctl_core),
        .chk_o(chk_core), .mbout_o(mbout_core),
        // The own output is compared within the clock; data comes from the falling edge.
        .slad_i(slad_oe_core ? slad : slad_fall), .slad_o(slad_core), .slad_oe_o(slad_oe_core),
        .ras_o(ras_core), .we_o(we_core), .dein_o(dein_core), .dein_next_o(dein_next),
        .refresh_o(refresh_core), .berl_i({!berl2_n, !berl1_n}), .berlout_o(berlout_core),
        .bussel_o(bussel), .bchk_o(bchk_core), .bchkin_i(bchkin_m), .master_o(master),
        .mbout_i(mbout), .ras_i(!ras_n), .we_i(!we_n), .dein_i(dein_check), .refresh_i(refresh));

    // ASSUMPTION: K56. ABCHK is not checked. It is the OR of CAS and WE at the array
    // (p.5-6), but when the MCU expects which level is not given.
    logic unused_ok;
    assign unused_ok = &{1'b0, abchk, dein_core};

endmodule
