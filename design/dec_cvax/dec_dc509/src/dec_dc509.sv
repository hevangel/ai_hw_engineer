// DEC CVAX Clock Chip (DC509 / 78135-GA, 21-24673-01)
// Precision 4-phase clock generator, CMOS/MOS fanout driver, microcycle sync,
// and 2-FF synchronized RESET (4-microcycle min stretch), ERR, and RDY logic.
// Sources: Bob Supnik CVAX (1987); DEC Digital Semiconductor Databook Vol. 2 (1987, 1989).

module dec_dc509 (
    input  logic       osc_in,       // 4x microcycle reference clock
    input  logic       rst_n,        // synchronous active-low initialization
    input  logic       pwr_ok,       // power-good (low forces reset_sync_n low)
    input  logic       reset_in_n,   // asynchronous board reset request (active-low)
    input  logic       err_in_n,     // asynchronous bus error input (active-low)
    input  logic       rdy_in_n,     // asynchronous CDAL ready input (active-low)
    input  logic       clk_en,       // phase advance enable

    output logic       phi1,
    output logic       phi2,
    output logic       phi3,
    output logic       phi4,
    output logic       mcyc_sync,    // asserted on phi1
    output logic       cpu_clk,      // full-swing CMOS clock (phi1 | phi2)
    output logic       fpa_clk,      // full-swing CMOS clock (phi1 | phi2)
    output logic [1:0] sup_clk,      // 2 support-chip CMOS clocks (phi1 | phi2)
    output logic [3:0] mos_clk,      // 4 MOS/TTL-level clocks (phi2 | phi3)
    output logic       reset_sync_n, // synchronized reset (>=4 microcycles, rises on phi1)
    output logic       err_sync_n,   // synchronized error (latched on phi3)
    output logic       rdy_sync_n    // synchronized ready (latched on phi4)
);
    logic [1:0] phase;
    logic       reset_ff1_n, reset_ff2_n;
    logic       err_ff1_n, err_ff2_n;
    logic       rdy_ff1_n, rdy_ff2_n;
    logic [2:0] stretch_cnt;
    logic       reset_reg_n;

    // One-hot phase decode and clock fanout outputs
    always_comb begin
        phi1         = (phase == 2'd0);
        phi2         = (phase == 2'd1);
        phi3         = (phase == 2'd2);
        phi4         = (phase == 2'd3);
        mcyc_sync    = phi1;
        cpu_clk      = phi1 || phi2;
        fpa_clk      = cpu_clk;
        sup_clk      = {2{cpu_clk}};
        mos_clk      = {4{phi2 || phi3}};
        // Immediately pull reset_sync_n low on brownout (!pwr_ok)
        reset_sync_n = pwr_ok && reset_reg_n;
    end

    always_ff @(posedge osc_in) begin
        if (!rst_n) begin
            phase       <= 2'd0;
            reset_ff1_n <= 1'b0;
            reset_ff2_n <= 1'b0;
            err_ff1_n   <= 1'b1;
            err_ff2_n   <= 1'b1;
            rdy_ff1_n   <= 1'b1;
            rdy_ff2_n   <= 1'b1;
            stretch_cnt <= 3'd4;
            reset_reg_n <= 1'b0;
            err_sync_n  <= 1'b1;
            rdy_sync_n  <= 1'b1;
        end else begin
            // 4-phase divider
            if (clk_en) begin
                phase <= phase + 2'd1;
            end

            // 2-FF synchronizers for async board control inputs
            reset_ff1_n <= pwr_ok && reset_in_n;
            reset_ff2_n <= reset_ff1_n;
            err_ff1_n   <= err_in_n;
            err_ff2_n   <= err_ff1_n;
            rdy_ff1_n   <= rdy_in_n;
            rdy_ff2_n   <= rdy_ff1_n;

            // ASSUMPTION: deterministic 4-microcycle minimum reset stretch after pwr_ok && reset_in_n
            if (!pwr_ok || !reset_ff2_n) begin
                reset_reg_n <= 1'b0;
                stretch_cnt <= 3'd4;
            end else if (clk_en) begin
                if (phi4 && stretch_cnt != 3'd0) begin
                    stretch_cnt <= stretch_cnt - 3'd1;
                    // On transition 1->0 at end of phi4, next cycle is phi1: release reset_reg_n
                    if (stretch_cnt == 3'd1) begin
                        reset_reg_n <= 1'b1;
                    end
                end
            end

            // Align synchronized ERR to phi3 and RDY to phi4
            if (phi3) err_sync_n <= err_ff2_n;
            if (phi4) rdy_sync_n <= rdy_ff2_n;
        end
    end

`ifdef FORMAL
    always_comb begin
        assert($onehot({phi1, phi2, phi3, phi4}));
        assert(mcyc_sync == phi1);
        assert(cpu_clk == fpa_clk);
        assert(sup_clk == {2{cpu_clk}});
        assert(mos_clk == {4{phi2 || phi3}});
        if (!pwr_ok) assert(!reset_sync_n);
    end
`endif
endmodule
