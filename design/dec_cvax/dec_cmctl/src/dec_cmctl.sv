module dec_cmctl #(
    parameter int         NUM_BANKS      = 4,
    parameter logic [4:0] BANK_SIZE_CODE = 5'h17
) (
    input  logic        clk,
    input  logic        rst_n,

    // CSR bus (0x20080100..0x20080144)
    input  logic        csr_req,
    input  logic        csr_wr,
    input  logic [29:0] csr_addr,
    input  logic [3:0]  csr_be,
    input  logic [31:0] csr_wdata,
    output logic        csr_hit,
    output logic        csr_ack,
    output logic [31:0] csr_rdata,

    // CPU / DMA memory request bus (30-bit physical address)
    input  logic        mem_req,
    input  logic        mem_wr,
    input  logic [29:0] mem_addr,
    input  logic [3:0]  mem_be,
    input  logic [31:0] mem_wdata,
    output logic        mem_ack,
    output logic [31:0] mem_rdata,
    output logic        mem_err,

    // 39-bit backing DRAM port (32 data + 7 SEC-DED check bits)
    output logic        dram_rd,
    output logic        dram_wr,
    output logic [29:0] dram_addr,
    output logic [31:0] dram_wdata,
    output logic [6:0]  dram_wchk,
    input  logic [31:0] dram_rdata,
    input  logic [6:0]  dram_rchk,

    // Status & interrupt outputs
    output logic        crd_irq,
    output logic        nxm_err,
    output logic [6:0]  ecc_syndrome
);
    import dec_cmctl_pkg::*;

    // CSR registers
    logic [31:0] cmcnf_q     [0:CMCTL_MAX_BANKS-1];
    logic [4:0]  cmcnf_siz_q [0:CMCTL_MAX_BANKS-1];
    logic        cmerr_rds_q;
    logic        cmerr_frq_q;
    logic        cmerr_crd_q;
    logic [19:0] cmerr_pg_q;
    logic [31:0] cmcsr_q;

    // CSR decode
    logic [7:0]  csr_off;
    logic [3:0]  csr_bank_idx;
    logic [31:0] csr_be_mask;

    assign csr_off      = {csr_addr[7:2], 2'b00};
    assign csr_bank_idx = csr_addr[5:2];
    assign csr_hit      = csr_req && (csr_addr[29:8] == CMCTL_BASE_ADDR[29:8]) && (csr_off <= CMCTL_OFF_CMCSR);
    assign csr_ack      = csr_hit;

    always_comb begin
        csr_be_mask = {
            {8{csr_be[3]}},
            {8{csr_be[2]}},
            {8{csr_be[1]}},
            {8{csr_be[0]}}
        };
    end

    // CSR read mux
    always_comb begin
        csr_rdata = 32'd0;
        if (csr_hit) begin
            if (csr_off < CMCTL_OFF_CMERR) begin
                csr_rdata = cmcnf_q[csr_bank_idx] | {27'd0, cmcnf_siz_q[csr_bank_idx]};
            end else if (csr_off == CMCTL_OFF_CMERR) begin
                csr_rdata = {cmerr_rds_q, cmerr_frq_q, cmerr_crd_q, cmerr_pg_q, 9'd0};
            end else if (csr_off == CMCTL_OFF_CMCSR) begin
                csr_rdata = cmcsr_q;
            end
        end
    end

    // Memory bank decode (ASSUMPTION: 4 MB window matched against cmcnf[i][26:20])
    logic        bank_hit;
    logic [31:0] mem_be_mask;
    logic        is_full_wr;
    logic        is_rmw;
    logic        is_rd;
    logic [31:0] enc_data_mux;
    logic [6:0]  enc_chk_out;
    logic [31:0] dec_data_out;
    logic        dec_sbe;
    logic        dec_dbe;
    logic [31:0] rmw_merged;

    assign mem_be_mask = {
        {8{mem_be[3]}},
        {8{mem_be[2]}},
        {8{mem_be[1]}},
        {8{mem_be[0]}}
    };

    always_comb begin
        bank_hit = 1'b0;
        if (!mem_addr[29]) begin
            for (int i = 0; i < NUM_BANKS; i++) begin
                if (cmcnf_q[i][CMCNF_ENB_BIT] && (mem_addr[28:22] == cmcnf_q[i][26:20])) begin
                    bank_hit = 1'b1;
                end
            end
        end
    end

    assign is_full_wr = mem_req && bank_hit && mem_wr && (mem_be == 4'hF);
    assign is_rmw     = mem_req && bank_hit && mem_wr && (mem_be != 4'hF);
    assign is_rd      = mem_req && bank_hit && !mem_wr;

    assign rmw_merged   = (dec_data_out & ~mem_be_mask) | (mem_wdata & mem_be_mask);
    assign enc_data_mux = is_rmw ? rmw_merged : mem_wdata;

    dec_cmctl_ecc u_ecc (
        .enc_data_in  (enc_data_mux),
        .enc_chk_out  (enc_chk_out),
        .dec_data_in  (dram_rdata),
        .dec_chk_in   (dram_rchk),
        .dec_data_out (dec_data_out),
        .dec_syndrome (ecc_syndrome),
        .dec_sbe      (dec_sbe),
        .dec_dbe      (dec_dbe)
    );

    // Backing DRAM and response combinational logic
    assign dram_addr  = {mem_addr[29:2], 2'b00};
    assign dram_rd    = is_rd || is_rmw;
    assign dram_wr    = is_full_wr || (is_rmw && !dec_dbe);
    assign dram_wdata = is_rmw ? rmw_merged : mem_wdata;
    assign dram_wchk  = cmcsr_q[CMCSR_DIAG_EN_BIT]
                        ? cmcsr_q[CMCSR_DIAG_CHK_MSB:CMCSR_DIAG_CHK_LSB]
                        : enc_chk_out;

    assign mem_ack    = mem_req;
    assign mem_rdata  = (is_rd || is_rmw) ? dec_data_out : 32'd0;
    assign nxm_err    = mem_req && !bank_hit;
    assign mem_err    = nxm_err || ((is_rd || is_rmw) && dec_dbe);
    assign crd_irq    = cmcsr_q[CMCSR_CRD_IE_BIT] && cmerr_crd_q;

    // Sink unused low address bits cleanly under -Wall
    wire _unused = &{1'b0, csr_addr[1:0], mem_addr[1:0]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < CMCTL_MAX_BANKS; i++) begin
                cmcnf_q[i]     <= 32'd0;
                cmcnf_siz_q[i] <= 5'd0;
            end
            cmerr_rds_q <= 1'b0;
            cmerr_frq_q <= 1'b0;
            cmerr_crd_q <= 1'b0;
            cmerr_pg_q  <= 20'd0;
            cmcsr_q     <= 32'd0;
        end else begin
            // CSR writes
            if (csr_hit && csr_wr) begin
                if (csr_off < CMCTL_OFF_CMERR) begin
                    cmcnf_q[csr_bank_idx] <= ((cmcnf_q[csr_bank_idx] & ~csr_be_mask) | (csr_wdata & csr_be_mask)) & CMCNF_RW_MASK;
                    if (csr_be[0] && csr_wdata[CMCNF_SIZ_REQ_BIT]) begin
                        cmcnf_siz_q[csr_bank_idx] <= (int'(csr_bank_idx) < NUM_BANKS) ? BANK_SIZE_CODE : 5'd0;
                    end
                end else if (csr_off == CMCTL_OFF_CMERR) begin
                    if (csr_be[3]) begin
                        if (csr_wdata[CMERR_RDS_BIT]) cmerr_rds_q <= 1'b0;
                        if (csr_wdata[CMERR_FRQ_BIT]) cmerr_frq_q <= 1'b0;
                        if (csr_wdata[CMERR_CRD_BIT]) cmerr_crd_q <= 1'b0;
                    end
                end else if (csr_off == CMCTL_OFF_CMCSR) begin
                    cmcsr_q <= ((cmcsr_q & ~csr_be_mask) | (csr_wdata & csr_be_mask)) & CMCSR_RW_MASK;
                end
            end

            // ECC error logging (takes priority over same-cycle W1C so errors are not dropped)
            if (is_rd || is_rmw) begin
                if (dec_dbe) begin
                    if (cmerr_rds_q || cmerr_crd_q) begin
                        cmerr_frq_q <= 1'b1;
                    end
                    cmerr_rds_q <= 1'b1;
                    cmerr_pg_q  <= mem_addr[CMERR_PG_MSB:CMERR_PG_LSB];
                end else if (dec_sbe) begin
                    if (cmerr_rds_q || cmerr_crd_q) begin
                        cmerr_frq_q <= 1'b1;
                    end
                    cmerr_crd_q <= 1'b1;
                    cmerr_pg_q  <= mem_addr[CMERR_PG_MSB:CMERR_PG_LSB];
                end
            end
        end
    end

`ifdef FORMAL
    always_comb begin
        if (rst_n) begin
            assert ((cmcsr_q & ~CMCSR_RW_MASK) == 32'd0);
            for (int i = 0; i < CMCTL_MAX_BANKS; i++) begin
                assert ((cmcnf_q[i] & ~CMCNF_RW_MASK) == 32'd0);
            end
            if (nxm_err) begin
                assert (!dram_wr && !dram_rd);
            end
            if (is_rmw && dec_dbe) begin
                assert (!dram_wr && mem_err);
            end
        end
    end
`endif

endmodule
