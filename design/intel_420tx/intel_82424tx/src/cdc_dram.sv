`timescale 1ns/1ps
// DRAM controller of the 82424TX for fast page mode SIMMs: five rows
// (RAS[4:0]#), two 32-bit banks interleaved on A2 (CAS[3:0]# and CAS[7:4]#),
// page mode by cycle type and CAS-before-RAS refresh every 15.6 us. One dword
// per request. The clock counts are this design's (ASSUMPTION A13), chosen for
// 70 ns parts at 33 MHz; they are not Intel's 82424TX timing.
module cdc_dram #(
    // 15.6 us in clocks of 33.3 and 25 MHz (shortened only in proofs)
    parameter logic [9:0] Refresh33 = 10'd520,
    parameter logic [9:0] Refresh25 = 10'd390
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // request, held until done
    input  wire logic        req,
    input  wire logic        we,
    input  wire logic        code,        // instruction fetch
    /* verilator lint_off UNUSEDSIGNAL */  // the row covers bits 31:25
    input  wire logic [31:2] addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire logic [2:0]  row,         // 0 to 4
    input  wire logic [3:0]  be,          // active high
    input  wire logic [31:0] wdata,
    output logic             done,
    output logic [31:0]      rdata,
    // configuration
    input  wire logic        page_write,  // 55h[0]
    input  wire logic        page_code,   // 55h[1]
    input  wire logic        page_read,   // 55h[6]
    input  wire logic        refresh_off, // 55h[2]
    input  wire logic        cas_wait,    // 58h[0]
    input  wire logic        mhz33,       // 50h[0]
    // DRAM, through the 82423TX for data
    output logic [4:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             we_n,
    output logic [10:0]      ma,
    input  wire logic [31:0] md_i,
    output logic [31:0]      md_o,
    output logic             md_oe
);
    typedef enum logic [3:0] {
        DIdle, DRowAddr, DRas, DWait, DCol, DCas, DDone,
        DRefCas, DRefRas
    } state_e;
    state_e      state_q;
    logic        open_q;                  // a page is open
    logic [2:0]  row_q;                   // its row
    logic [10:0] page_q;                  // its row address
    logic [1:0]  ref_q;                   // clocks of RAS low in a refresh
    logic [9:0]  timer_q;
    logic        pending_q;               // a refresh is due

    // Multiplexed address: 82434LX data sheet, table 12.
    logic [10:0] row_addr, col_addr;
    assign row_addr = {addr[24], addr[22], addr[20:12]};
    assign col_addr = {addr[23], addr[21], addr[11:3]};

    logic hit, expired, keep;
    assign hit     = open_q && row_q == row && page_q == row_addr;
    assign expired = timer_q >= (mhz33 ? Refresh33 : Refresh25) - 10'd1;
    assign keep    = we ? page_write : code ? page_code : page_read;

    assign done = state_q == DDone;

    // RAS precharge (two clocks) needs no counter: closing a page takes one
    // clock in DIdle, and at least one more passes before RAS falls again.
    logic [7:0] cas_sel;
    assign cas_sel = ~(addr[2] ? {we ? be : 4'hF, 4'h0}
                               : {4'h0, we ? be : 4'hF});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= DIdle; open_q <= 1'b0; row_q <= '0; page_q <= '0;
            ref_q <= '0; timer_q <= '0; pending_q <= 1'b0;
            ras_n <= '1; cas_n <= '1; we_n <= 1'b1; ma <= '0;
            md_o <= '0; md_oe <= 1'b0; rdata <= '0;
        end else begin
            timer_q <= expired ? '0 : timer_q + 10'd1;
            if (expired && !refresh_off) pending_q <= 1'b1;

            unique case (state_q)
                DIdle: if (pending_q) begin
                    if (open_q) begin               // close the page first
                        open_q <= 1'b0;
                        ras_n <= '1;
                    end else begin
                        cas_n <= '0;                // CAS before RAS
                        state_q <= DRefCas;
                    end
                end else if (req) begin
                    if (hit) begin
                        ma <= col_addr;
                        we_n <= !we;
                        md_o <= wdata;
                        md_oe <= we;
                        state_q <= cas_wait ? DWait : DCol;
                    end else if (open_q) begin
                        open_q <= 1'b0;
                        ras_n <= '1;
                    end else begin
                        ma <= row_addr;
                        state_q <= DRowAddr;
                    end
                end
                DRowAddr: begin                      // address set up
                    ras_n <= ~(5'b00001 << row);
                    open_q <= 1'b1;
                    row_q <= row;
                    page_q <= row_addr;
                    state_q <= DRas;
                end
                DRas: begin                          // row address hold
                    ma <= col_addr;
                    we_n <= !we;
                    md_o <= wdata;
                    md_oe <= we;
                    state_q <= cas_wait ? DWait : DCol;
                end
                DWait: state_q <= DCol;
                DCol: begin
                    cas_n <= cas_sel;
                    state_q <= DCas;
                end
                DCas: begin
                    if (!we) rdata <= md_i;
                    cas_n <= '1;
                    we_n <= 1'b1;
                    md_oe <= 1'b0;
                    state_q <= DDone;
                end
                DDone: begin
                    if (!keep) begin
                        open_q <= 1'b0;
                        ras_n <= '1;
                    end
                    state_q <= DIdle;
                end
                DRefCas: begin
                    ras_n <= '0;
                    ref_q <= '0;
                    state_q <= DRefRas;
                end
                DRefRas: begin
                    ref_q <= ref_q + 2'd1;
                    if (ref_q == 2'd0) cas_n <= '1;
                    if (ref_q == 2'd2) begin
                        ras_n <= '1;
                        // an interval ending right now is not lost
                        pending_q <= expired && !refresh_off;
                        state_q <= DIdle;
                    end
                end
                default: state_q <= DIdle;
            endcase
        end
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    logic       f_refresh;
    logic [1:0] f_low, f_high;           // clocks RAS has been low, high
    logic [4:0] f_wait;                  // clocks a refresh has been due
    assign f_refresh = state_q == DRefCas || state_q == DRefRas;
    always_ff @(posedge clk) begin
        if (!rst_n || ras_n == 5'h1F) f_low <= '0;
        else if (f_low != 2'd3) f_low <= f_low + 2'd1;
        if (!rst_n || ras_n != 5'h1F) f_high <= '0;
        else if (f_high != 2'd3) f_high <= f_high + 2'd1;
        if (!rst_n || !pending_q) f_wait <= '0;
        else f_wait <= f_wait + 5'd1;
    end

    always_comb if (rst_n) begin
        // One row at a time, except for a refresh
        if (!f_refresh) assert ((~ras_n & (~ras_n - 5'd1)) == 5'd0);
        // WE# and the data bus are driven only around CAS#
        assert (state_q <= DRefRas);
        if (state_q != DWait && state_q != DCol && state_q != DCas)
            assert (we_n && !md_oe);
        // CAS in an access: the row has been open two clocks
        if (state_q == DCas) assert (ras_n != 5'h1F && f_low >= 2'd1
                                     && cas_n != 8'hFF);
        if (!f_refresh && state_q != DCas) assert (cas_n == 8'hFF);
        // A write has WE# and data before CAS# falls
        if (state_q == DCas && !we_n) assert (md_oe);
        // The open page is the one RAS selects
        if (!f_refresh && state_q != DIdle && state_q != DRowAddr
            && state_q != DDone) assert (open_q);
        if (!f_refresh) assert (open_q == (ras_n != 5'h1F));
        if (state_q == DRowAddr) assert (!open_q);
        // A due refresh is served soon
        assert (f_wait < 5'd24);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // RAS precharge of two clocks, and RAS low three at least
        if ($past(ras_n) == 5'h1F && ras_n != 5'h1F) assert ($past(f_high) >= 2'd1);
        if ($past(ras_n) != 5'h1F && ras_n == 5'h1F) assert ($past(f_low) >= 2'd2);
        // CAS before RAS: the column strobes lead into a refresh
        if (state_q == DRefRas && $past(state_q) == DRefCas)
            assert ($past(cas_n) == 8'h00 && cas_n == 8'h00);
        if ($past(done)) assert (!done);
        cover (done && !we);
        cover (done && we && page_q != 11'd0);
        cover (state_q == DRefRas);
    end
`endif
endmodule
