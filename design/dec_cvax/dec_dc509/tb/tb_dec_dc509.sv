// Simulation testbench for DEC CVAX Clock DC509 vs independent Python cycle-exact oracle
module tb_dec_dc509;
    logic       osc_in = 1'b0;
    logic       rst_n = 1'b0;
    logic       pwr_ok = 1'b0;
    logic       reset_in_n = 1'b1;
    logic       err_in_n = 1'b1;
    logic       rdy_in_n = 1'b1;
    logic       clk_en = 1'b1;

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

    int fd_in, fd_out, rc;
    int r_i, p_i, ri_i, ei_i, dy_i, en_i;
    string line;
    int count = 0;

    initial begin
        fd_in  = $fopen("design/dec_cvax/dec_dc509/work/stim.txt", "r");
        fd_out = $fopen("design/dec_cvax/dec_dc509/work/out.txt", "w");
        if (fd_in == 0 || fd_out == 0) begin
            $display("ERROR: cannot open stim.txt or out.txt");
            $fatal(1);
        end
        while ($fgets(line, fd_in) != 0) begin
            rc = $sscanf(line, "%d %d %d %d %d %d", r_i, p_i, ri_i, ei_i, dy_i, en_i);
            if (rc == 6) begin
                rst_n      = r_i[0];
                pwr_ok     = p_i[0];
                reset_in_n = ri_i[0];
                err_in_n   = ei_i[0];
                rdy_in_n   = dy_i[0];
                clk_en     = en_i[0];
                #5 osc_in  = 1'b1;
                #5 osc_in  = 1'b0;
                $fwrite(fd_out, "%0d %0d %0d %0d %0d %0d %0d %0x %0x %0d %0d %0d\n",
                        phi1, phi2, phi3, phi4, mcyc_sync, cpu_clk, fpa_clk,
                        sup_clk, mos_clk, reset_sync_n, err_sync_n, rdy_sync_n);
                count = count + 1;
            end
        end
        $fclose(fd_in);
        $fclose(fd_out);
        $display("DC509_DONE cycles=%0d", count);
        $finish;
    end
endmodule
