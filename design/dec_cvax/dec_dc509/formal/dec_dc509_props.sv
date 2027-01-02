// Formal property wrapper for DEC CVAX Clock DC509 (dec_dc509)
module dec_dc509_props (
    input logic osc_in,
    input logic rst_n,
    input logic pwr_ok,
    input logic reset_in_n,
    input logic err_in_n,
    input logic rdy_in_n,
    input logic clk_en
);
    logic       phi1, phi2, phi3, phi4, mcyc_sync;
    logic       cpu_clk, fpa_clk;
    logic [1:0] sup_clk;
    logic [3:0] mos_clk;
    logic       reset_sync_n, err_sync_n, rdy_sync_n;

    dec_dc509 dut (
        .osc_in       (osc_in),
        .rst_n        (rst_n),
        .pwr_ok       (pwr_ok),
        .reset_in_n   (reset_in_n),
        .err_in_n     (err_in_n),
        .rdy_in_n     (rdy_in_n),
        .clk_en       (clk_en),
        .phi1         (phi1),
        .phi2         (phi2),
        .phi3         (phi3),
        .phi4         (phi4),
        .mcyc_sync    (mcyc_sync),
        .cpu_clk      (cpu_clk),
        .fpa_clk      (fpa_clk),
        .sup_clk      (sup_clk),
        .mos_clk      (mos_clk),
        .reset_sync_n (reset_sync_n),
        .err_sync_n   (err_sync_n),
        .rdy_sync_n   (rdy_sync_n)
    );

`ifdef FORMAL
    logic past_valid;
    initial past_valid = 1'b0;
    always_ff @(posedge osc_in) past_valid <= 1'b1;

    always_comb begin
        if (!past_valid) assume(!rst_n);
        else             assume(rst_n);
    end

    always_ff @(posedge osc_in) begin
        if (past_valid && !$past(rst_n)) begin
            assert(phi1 && !phi2 && !phi3 && !phi4);
            assert(!reset_sync_n);
            assert(err_sync_n);
            assert(rdy_sync_n);
        end

        if (past_valid && $past(rst_n)) begin
            // Exact phase rotation when clk_en=1, hold when clk_en=0
            if ($past(clk_en)) begin
                if ($past(phi1)) assert(phi2);
                if ($past(phi2)) assert(phi3);
                if ($past(phi3)) assert(phi4);
                if ($past(phi4)) assert(phi1);
            end else begin
                assert({phi4, phi3, phi2, phi1} == $past({phi4, phi3, phi2, phi1}));
            end

            // reset_sync_n rising edge (when pwr_ok stayed high) occurs strictly on phi1
            if (!$past(reset_sync_n) && reset_sync_n && $past(pwr_ok)) begin
                assert(phi1);
            end

            // Cover key functional scenarios
            cover($past(rst_n) && !$past(reset_sync_n) && reset_sync_n && $past(pwr_ok) && phi1);
            cover(!err_sync_n);
            cover($past(!err_sync_n) && err_sync_n);
            cover(!rdy_sync_n);
            cover($past(reset_sync_n) && !reset_sync_n && pwr_ok);
            cover(!$past(clk_en) && {phi4, phi3, phi2, phi1} == $past({phi4, phi3, phi2, phi1}));
        end
    end
`endif
endmodule
