// Socket 7 pin interface of the AMD-640 (data sheet 21090C sections 3 and 5.1)
// in front of the transaction level host port. Pins as on the P5 processor
// bus (Intel 241428-003 chapters 5 and 6): single and burst cycles with
// BRDY#, KEN#, WB/WT#, BOFF#, interrupt acknowledge and special cycles, and
// inquire cycles before a PCI master reaches DRAM: AHOLD, EADS# with INV for a
// write, HITM# and the write-back of a modified line. A processor cycle that
// waits for the PCI bus is backed off meanwhile, so the write-back can run.
//
// ASSUMPTION A12: lines are cached write-back (WB/WT# high) wherever the
// address is cacheable and not write protected. NA# pipelining is not used.
`default_nettype none
module amd640_socket7 (
    input  wire logic        clk,
    input  wire logic        rst_n,

    // processor bus
    input  wire logic        ads_n, m_io_n, d_c_n, w_r_n, cache_n,
    input  wire logic [31:3] a,
    input  wire logic [7:0]  be_n,
    input  wire logic [63:0] d_i,           // from the processor
    output logic [63:0]      d_o,           // to the processor
    output logic             brdy_n, ken_n, wb_wt_n, boff_n,
    output logic             ahold, eads_n, inv,
    input  wire logic        hitm_n,
    output logic [31:5]      a_snoop,

    // 8259 pair in the southbridge
    output logic             inta_n,
    input  wire logic [7:0]  int_vector,

    // northbridge host port
    output logic             host_req, host_io, host_we,
    output logic [31:3]      host_addr,
    output logic [7:0]       host_be,
    output logic [63:0]      host_wdata,
    input  wire logic        host_ack, host_boff,
    input  wire logic [63:0] host_rdata,
    input  wire logic        dec_cacheable, dec_wp,

    input  wire logic        snoop_valid,
    input  wire logic        snoop_inv,
    input  wire logic [31:5] snoop_addr,
    output logic             snoop_done,
    output logic             host_boff_req
);
    typedef enum logic [2:0] {S_IDLE, S_SETUP, S_REQ, S_INTA, S_READY, S_GAP}
        state_t;
    state_t      state;
    logic        mem, data_code, write, cacheable, burst;
    logic [1:0]  beat, first;
    logic [31:5] line;
    logic [2:0]  inta_cnt;

    assign host_req  = state == S_REQ;
    assign host_io   = !mem;
    assign host_we   = write;
    assign host_addr = {line, write && burst ? beat : first ^ beat};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= S_IDLE; mem <= 1'b0; data_code <= 1'b0; write <= 1'b0;
            cacheable <= 1'b0; burst <= 1'b0; beat <= 2'd0; first <= 2'd0;
            line <= 27'h0; inta_cnt <= 3'd0; host_be <= 8'h0;
            host_wdata <= 64'h0; d_o <= 64'h0; brdy_n <= 1'b1; ken_n <= 1'b1; wb_wt_n <= 1'b0;
            boff_n <= 1'b1; inta_n <= 1'b1;
        end else begin
            brdy_n <= 1'b1;
            ken_n  <= 1'b1;
            boff_n <= 1'b1;
            unique case (state)
                S_IDLE: if (!ads_n && boff_n) begin
                    mem <= m_io_n; data_code <= d_c_n; write <= w_r_n;
                    cacheable <= !cache_n; burst <= !cache_n && w_r_n;
                    beat <= 2'd0; first <= a[4:3]; line <= a[31:5];
                    host_be <= ~be_n;
                    state <= S_SETUP;
                end
                S_SETUP: begin
                    host_wdata <= d_i;
                    if (mem || data_code) state <= S_REQ;
                    else if (!write) begin               // interrupt acknowledge
                        inta_n <= 1'b0; inta_cnt <= 3'd7; state <= S_INTA;
                    end else begin                       // special cycle
                        brdy_n <= 1'b0; burst <= 1'b0; state <= S_READY;
                    end
                end
                S_INTA: begin
                    if (inta_cnt != 3'd0) inta_cnt <= inta_cnt - 3'd1;
                    else begin
                        d_o <= {56'h0, int_vector};
                        inta_n <= 1'b1; brdy_n <= 1'b0; burst <= 1'b0;
                        state <= S_READY;
                    end
                end
                S_REQ: if (host_ack) begin
                    if (host_boff) begin boff_n <= 1'b0; state <= S_IDLE; end
                    else begin
                        d_o    <= host_rdata;
                        brdy_n <= 1'b0;
                        if (beat == 2'd0)
                            wb_wt_n <= mem && dec_cacheable && !dec_wp;
                        // the first BRDY# with KEN# makes a read a line fill
                        if (!write && beat == 2'd0) begin
                            ken_n <= !(mem && dec_cacheable);
                            burst <= mem && cacheable && dec_cacheable;
                        end
                        state <= S_READY;
                    end
                end
                S_READY: begin                  // processor samples BRDY# here
                    if (burst && beat != 2'd3) begin
                        beat <= beat + 2'd1;
                        state <= S_GAP;
                    end else state <= S_IDLE;
                end
                S_GAP: state <= S_SETUP;        // next write data appears
                default: state <= S_IDLE;
            endcase
        end
    end

    // ---- inquire cycles -------------------------------------------
    typedef enum logic [2:0] {I_IDLE, I_HOLD, I_SETTLE, I_EADS, I_WAIT1,
                              I_WAIT2, I_CHECK, I_DONE} snp_t;
    snp_t snp;
    assign ahold         = snp != I_IDLE && snp != I_DONE;
    assign eads_n        = snp != I_EADS;
    assign snoop_done    = snp == I_DONE;
    // HITM# stays low until the modified line has been written back.
    assign host_boff_req = snp == I_CHECK && !hitm_n;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            snp <= I_IDLE; a_snoop <= 27'h0; inv <= 1'b0;
        end else unique case (snp)
            I_IDLE: if (snoop_valid) begin
                a_snoop <= snoop_addr; inv <= snoop_inv; snp <= I_HOLD;
            end
            I_HOLD:   snp <= I_SETTLE;
            I_SETTLE: snp <= I_EADS;
            I_EADS:   snp <= I_WAIT1;
            I_WAIT1:  snp <= I_WAIT2;
            I_WAIT2:  snp <= I_CHECK;
            I_CHECK:  if (hitm_n) snp <= I_DONE;
            default:  snp <= I_IDLE;
        endcase
    end

`ifdef FORMAL
    // Transfers since the last ADS#; they track the beat counter.
    logic [2:0] f_beats;
    logic       f_past = 1'b0;
    always_ff @(posedge clk) begin
        f_past <= rst_n;
        if (!rst_n || state == S_IDLE && !ads_n && boff_n) f_beats <= 3'd0;
        else if (!brdy_n) f_beats <= f_beats + 3'd1;
        if (rst_n && f_past) begin
            assert (state <= S_GAP);
            if (state == S_SETUP || state == S_REQ || state == S_INTA
                || state == S_READY || state == S_GAP)
                assert (f_beats == {1'b0, beat});
            assert (brdy_n == (state != S_READY));
            if (state == S_GAP) assert (burst && beat != 2'd0);
        end
    end
`endif
endmodule
`default_nettype wire
