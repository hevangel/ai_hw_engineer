// Memory side of the L2 controller: finds the bank of a physical DRAM address,
// runs the access on the DRAM sequencer and applies ECC. A partial write to an
// ECC bank is done as read-modify-write so the check bits stay valid.
`default_nettype none
module amd640_mem_if (
    input  wire logic          clk,
    input  wire logic          rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    // verilator lint_on UNUSEDSIGNAL

    input  wire logic          req,          // held until ack
    input  wire logic          we,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [31:0]   addr,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic [7:0]    be,
    input  wire logic [63:0]   wdata,
    output logic               ack,
    output logic [63:0]        rdata,

    output logic               set_sbe,
    output logic               set_mbe,
    output logic [2:0]         bank,

    // DRAM sequencer
    output logic               dram_req,
    output logic               dram_we,
    output logic [29:0]        dram_addr,
    output logic [7:0]         dram_be,
    output logic [63:0]        dram_wdata,
    output logic [7:0]         dram_wcheck,
    input  wire logic          dram_ack,
    input  wire logic [63:0]   dram_rdata,
    input  wire logic [7:0]    dram_rcheck
);
    logic bank_hit;
    amd640_bank u_bank (.cfg, .addr(addr[29:22]), .hit(bank_hit), .bank);

    // 6Eh bit 7 selects ECC; bits 2-0 enable it per bank pair.
    logic        ecc_on, rmw, merged_phase;
    logic [63:0] corrected, merged;
    logic        single_err, double_err;
    assign ecc_on = cfg[8*'h6E + 7] && cfg[{7'h6E, 1'b0, bank[2:1]}];
    assign rmw    = ecc_on && we && be != 8'hFF;

    amd640_ecc u_ecc (
        .enc_data(dram_wdata), .enc_check(dram_wcheck), .dec_data(dram_rdata),
        .dec_check(dram_rcheck), .corrected, .single_err, .double_err
    );

    assign dram_req   = req;
    assign dram_we    = we && !(rmw && !merged_phase);
    assign dram_addr  = addr[29:0];
    assign dram_be    = rmw ? 8'hFF : be;
    assign dram_wdata = rmw ? merged : wdata;
    assign ack        = dram_ack && !(rmw && !merged_phase);
    assign rdata      = ecc_on ? corrected : dram_rdata;

    logic read_done;
    assign read_done = dram_ack && ecc_on && !dram_we;
    assign set_sbe   = read_done && single_err;
    assign set_mbe   = read_done && double_err;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            merged_phase <= 1'b0; merged <= 64'h0;
        end else if (dram_ack) begin
            if (rmw && !merged_phase) begin
                for (int i = 0; i < 8; i++)
                    merged[8*i +: 8] <= be[i] ? wdata[8*i +: 8]
                                              : corrected[8*i +: 8];
                merged_phase <= 1'b1;
            end else
                merged_phase <= 1'b0;
        end
    end

    logic unused;
    assign unused = &{1'b0, bank_hit};
endmodule
`default_nettype wire
