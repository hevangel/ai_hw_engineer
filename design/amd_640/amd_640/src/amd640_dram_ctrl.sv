// DRAM sequencer: one 64-bit access or one refresh at a time, for FPM, EDO
// and SDRAM banks. RAS#/CAS# phase lengths follow register 64h, 66h and 6Ch.
// ASSUMPTION A10: every access closes its page (65h bits 7-6 = 00 behaviour);
// open-page and idle-close modes are not modelled.
`default_nettype none
module amd640_dram_ctrl (
    input  wire logic          clk,
    input  wire logic          rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    // verilator lint_on UNUSEDSIGNAL

    input  wire logic          req,
    input  wire logic          we,
    input  wire logic [29:0]   addr,
    input  wire logic [2:0]    bank,
    input  wire logic [7:0]    be,
    input  wire logic [63:0]   wdata,
    input  wire logic [7:0]    wcheck,
    output logic               ack,       // one cycle: access complete
    output logic [63:0]        rdata,
    output logic [7:0]         rcheck,

    input  wire logic          ref_req,
    output logic               ref_done,

    output logic [13:0]        ma,
    output logic [5:0]         ras_n,     // SDRAM: chip select
    output logic [7:0]         cas_n,     // SDRAM: DQM
    output logic               sras_n,
    output logic               scas_n,
    output logic               we_n,
    output logic [63:0]        md_o,
    output logic [7:0]         md_check_o,
    output logic               md_oe,
    input  wire logic [63:0]   md_i,
    input  wire logic [7:0]    md_check_i
);
    typedef enum logic [3:0] {
        IDLE, ROW, RCD, CAS, DATA, PRE, REF_SETUP, REF_RAS
    } state_t;
    state_t state;

    logic [7:0] r64;
    logic [1:0] pair, dtype;
    logic [2:0] map_type;
    logic       sdram, edo;
    logic [3:0] t_rp, t_ras, t_cas, t_wp, t_cac, t_rcd, t_cl;
    logic [3:0] cnt;
    logic       refreshing;

    assign r64   = cfg[8*'h64 +: 8];
    assign pair  = bank[2:1];
    assign dtype = cfg[8*'h60 + 2*pair +: 2];
    assign sdram = dtype == 2'b11;
    assign edo   = dtype == 2'b01;
    assign map_type = (pair == 2'd0) ? cfg[8*'h58+5 +: 3]
                    : (pair == 2'd1) ? cfg[8*'h58+1 +: 3]
                    : cfg[8*'h59+5 +: 3];

    // Timing decode, in HCLK periods.
    always_comb begin
        unique case (r64[7:6])
            2'b00: t_rp = 4'd2;  2'b01: t_rp = 4'd3;
            2'b10: t_rp = 4'd4;  default: t_rp = 4'd6;
        endcase
        if (sdram && cfg[8*'h66 + 1] && t_rp > 4'd1) t_rp = t_rp - 4'd1;
        unique case (r64[5:4])
            2'b00: t_ras = 4'd3; 2'b01: t_ras = 4'd4;
            2'b10: t_ras = 4'd5; default: t_ras = 4'd6;
        endcase
        unique case (r64[3:2])                                  // table 7-8
            2'b00: t_cas = edo ? 4'd4 : 4'd1;
            2'b01: t_cas = edo ? 4'd1 : 4'd2;
            2'b10: t_cas = edo ? 4'd2 : 4'd3;
            default: t_cas = edo ? 4'd3 : 4'd4;
        endcase
        t_wp  = r64[1] ? 4'd2 : 4'd1;
        t_cac = r64[0] ? 4'd2 : 4'd1;
        t_cl  = cfg[8*'h6C + 3] ? 4'd3 : 4'd2;
        t_rcd = sdram ? (cfg[8*'h66 + 0] ? 4'd1 : 4'd2)
                      : (cfg[8*'h67 + 7] ? 4'd2 : 4'd1);
    end

    logic [13:0] row, col;
    amd640_ma_map u_map (
        .sdram(sdram), .map_type(map_type), .a(addr), .precharge_all(1'b1),
        .row(row), .col(col)
    );

    logic [3:0] data_len;
    assign data_len = sdram ? (we ? 4'd1 : t_cl) : (we ? t_wp : t_cas);

    // Pin decode.
    always_comb begin
        ma     = 14'h0;
        ras_n  = 6'h3F;
        cas_n  = 8'hFF;
        sras_n = 1'b1;
        scas_n = 1'b1;
        we_n   = 1'b1;
        md_oe  = 1'b0;
        unique case (state)
            ROW: begin
                ma = row;
                ras_n[bank] = 1'b0;
                if (sdram) sras_n = 1'b0;                       // ACTIVATE
            end
            RCD: begin
                ma = sdram ? row : col;
                if (!sdram) ras_n[bank] = 1'b0;
                md_oe = we && !sdram;
                we_n  = !(we && !sdram);
            end
            CAS: begin
                ma = col;
                md_oe = we;
                we_n  = !we;
                ras_n[bank] = 1'b0;
                if (sdram) begin                                // READ/WRITE
                    scas_n = 1'b0;
                    cas_n  = we ? ~be : 8'h00;
                end
            end
            DATA: begin
                ma = col;
                md_oe = we && !sdram;
                if (!sdram) begin
                    ras_n[bank] = 1'b0;
                    cas_n = we ? ~be : 8'h00;
                    we_n  = !we;
                end
            end
            REF_SETUP: if (cfg[8*'h6B + 7] && !sdram) cas_n = 8'h00; // CBR
            REF_RAS: begin
                ras_n = 6'h00;
                if (sdram) begin sras_n = 1'b0; scas_n = 1'b0; end
                else if (cfg[8*'h6B + 7]) cas_n = 8'h00;
            end
            default: ;
        endcase
    end

    assign md_o       = wdata;
    assign md_check_o = wcheck;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; cnt <= 4'd0; ack <= 1'b0; ref_done <= 1'b0;
            rdata <= 64'h0; rcheck <= 8'h0; refreshing <= 1'b0;
        end else begin
            ack      <= 1'b0;
            ref_done <= 1'b0;
            if (cnt != 4'd0) cnt <= cnt - 4'd1;
            unique case (state)
                // ref_done: the pending count drops one clock later
                IDLE: if (ref_req && !ref_done) begin
                    state <= REF_SETUP; refreshing <= 1'b1;
                end else if (req && !ack) begin
                    state <= ROW; refreshing <= 1'b0;
                end
                ROW: begin
                    state <= RCD;
                    cnt   <= t_rcd - 4'd1;
                end
                RCD: if (cnt == 4'd0) begin
                    state <= CAS;
                    cnt   <= sdram ? 4'd0 : t_cac - 4'd1;
                end
                CAS: if (cnt == 4'd0) begin
                    state <= DATA;
                    cnt   <= data_len - 4'd1;
                end
                DATA: if (cnt == 4'd0) begin
                    if (!we) begin rdata <= md_i; rcheck <= md_check_i; end
                    state <= PRE;
                    cnt   <= t_rp - 4'd1;
                end
                PRE: if (cnt == 4'd0) begin
                    state    <= IDLE;
                    ack      <= !refreshing;
                    ref_done <= refreshing;
                end
                REF_SETUP: begin state <= REF_RAS; cnt <= t_ras - 4'd1; end
                REF_RAS: if (cnt == 4'd0) begin
                    state <= PRE;
                    cnt   <= t_rp - 4'd1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
