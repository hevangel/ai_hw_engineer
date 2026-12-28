`timescale 1ns/1ps
// PCI configuration registers of the 82424TX. The source of every register,
// write mask and reset value is in spec/spec.md.
module cdc_cfg #(
    parameter logic [2:0] CPU_TYPE = 3'b010,  // HCS[7:5]; 010 = DX2 or DX4
    parameter logic [2:0] L2_STRAP = 3'b111   // SCC[7:5]: size, then present
) (
    input  wire logic             clk,
    input  wire logic             rst_n,
    input  wire logic             we,
    input  wire logic [7:0]       addr,
    input  wire logic [7:0]       wdata,
    output logic [7:0]            rdata,
    input  wire logic             ev_target_abort,
    input  wire logic             ev_master_abort,
    input  wire logic             ev_shutdown,
    output logic                  mem_access_en,  // PCICMD[1]
    output logic                  l1_en,          // HCS[2]
    output logic [7:0]            scc,
    output logic [6:0][7:0]       pam,
    output logic [4:0][7:0]       drb,
    output logic [7:0]            smram,
    output logic [5:0]            dram_mode, // {33 MHz, CAS wait, refresh off,
                                             //  page read, code, write}
    output logic [7:0]            hbc,      // 53h
    output logic [7:0]            pbc,      // 54h
    output logic [3:0]            mlt       // 0Dh
);
    logic       mae_q, perre_q, serre_q, rtas_q, rmas_q;
    logic [3:0] mlt_q;
    logic [1:0] dfc_q;
    logic       flce_q, hof_q;
    logic [4:0] scc_q;
    logic [7:0] hbc_q, pbc_q, r55_q, r56_q, dramt_q, errcmd_q;
    logic       shdn_q;           // 71h[0], shutdown cycle seen
    logic       sopen_q, scls_q, slock_q, smrame_q;

    assign mem_access_en = mae_q;
    assign l1_en = flce_q;
    assign scc   = {L2_STRAP, scc_q};
    assign dram_mode = {hof_q, dramt_q[0], r55_q[2], r55_q[6], r55_q[1:0]};
    assign hbc = hbc_q;
    assign pbc = pbc_q;
    assign mlt = mlt_q;
    assign smram = {1'b0, sopen_q, scls_q, slock_q, smrame_q, 3'b000};

    always_comb begin
        unique case (addr)
            8'h00: rdata = 8'h86;
            8'h01: rdata = 8'h80;
            8'h02: rdata = 8'h83;
            8'h03: rdata = 8'h04;
            8'h04: rdata = {1'b0, perre_q, 3'b000, 1'b1, mae_q, 1'b0};
            8'h05: rdata = {7'h00, serre_q};
            8'h06: rdata = 8'h40;
            8'h07: rdata = {2'b00, rmas_q, rtas_q, 4'h2};
            8'h0B: rdata = 8'h06;
            8'h0D: rdata = {mlt_q, 4'h0};
            8'h50: rdata = {CPU_TYPE, 2'b00, flce_q, 1'b0, hof_q};
            8'h51: rdata = {dfc_q, 6'h00};
            8'h52: rdata = scc;
            8'h53: rdata = hbc_q;
            8'h54: rdata = pbc_q;
            8'h55: rdata = r55_q;
            8'h56: rdata = r56_q;
            8'h57: rdata = smram;
            8'h58: rdata = dramt_q;
            8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F:
                   rdata = pam[3'(addr - 8'h59)];
            8'h60, 8'h61, 8'h62, 8'h63, 8'h64:
                   rdata = drb[addr[2:0]];
            8'h70: rdata = errcmd_q;
            8'h71: rdata = {7'h00, shdn_q};   // no other error source yet
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mae_q <= 1'b1; perre_q <= 1'b0; serre_q <= 1'b0;
            rtas_q <= 1'b0; rmas_q <= 1'b0; mlt_q <= 4'h2;
            flce_q <= 1'b0; hof_q <= 1'b0; dfc_q <= 2'b10; scc_q <= '0;
            hbc_q <= '0; pbc_q <= '0; r55_q <= '0; r56_q <= '0;
            dramt_q <= '0; errcmd_q <= '0; shdn_q <= 1'b0;
            sopen_q <= 1'b0; scls_q <= 1'b0; slock_q <= 1'b0; smrame_q <= 1'b0;
            pam <= {48'h0, 8'h0F};
            drb <= {5{8'h02}};
        end else begin
            if (we) begin
                unique case (addr)
                    8'h04: {perre_q, mae_q} <= {wdata[6], wdata[1]};
                    8'h05: serre_q <= wdata[0];
                    8'h07: {rmas_q, rtas_q} <= {rmas_q, rtas_q} & ~wdata[5:4];
                    8'h0D: mlt_q <= wdata[7:4];
                    8'h50: {flce_q, hof_q} <= {wdata[2], wdata[0]};
                    8'h51: dfc_q <= wdata[7:6];
                    8'h52: scc_q <= wdata[4:0];
                    8'h53: hbc_q <= wdata & 8'h0B;
                    8'h54: pbc_q <= wdata & 8'h07;
                    8'h55: r55_q <= wdata;
                    8'h56: r56_q <= wdata;
                    // Once locked only the close bit changes, and opening is off.
                    8'h57: if (slock_q) scls_q <= wdata[5];
                           else begin
                               sopen_q  <= wdata[6] && !wdata[4];
                               scls_q   <= wdata[5];
                               slock_q  <= wdata[4];
                               smrame_q <= wdata[3];
                           end
                    8'h58: dramt_q <= wdata & 8'h01;
                    8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F:
                           pam[3'(addr - 8'h59)] <= wdata & 8'h77;
                    8'h60, 8'h61, 8'h62, 8'h63, 8'h64:
                           drb[addr[2:0]] <= wdata;
                    8'h70: errcmd_q <= wdata & 8'hC7;
                    8'h71: shdn_q <= shdn_q && !wdata[0];
                    default: ;
                endcase
            end
            // A new event wins over a clear in the same clock.
            if (ev_target_abort) rtas_q <= 1'b1;
            if (ev_master_abort) rmas_q <= 1'b1;
            if (ev_shutdown) shdn_q <= 1'b1;
        end
    end
endmodule
