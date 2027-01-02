`timescale 1ns/1ps
// Intel486 bus slave of the 82424TX. It answers each transfer with BRDY#, so a
// cache line fill (BLAST# high) simply continues with the next address the CPU
// drives. Memory goes to the DRAM port or to the PCI port as the decoder says;
// I/O goes to the CDC's registers or to PCI. The two downstream ports hold a
// request until done. Bus rules: Intel486 data sheet 9.2 and 10.2; forwarding:
// 82434LX data sheet 4 (host interface signals).
module cdc_host (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // Intel486 pins
    input  wire logic        ads_n,
    input  wire logic        m_io_n,     // M/IO#: 1 memory
    input  wire logic        d_c_n,      // D/C#:  1 data
    input  wire logic        w_r_n,      // W/R#:  1 write
    input  wire logic [31:2] a,
    input  wire logic [3:0]  be_n,
    input  wire logic [31:0] d_i,
    output logic [31:0]      d_o,
    input  wire logic        blast_n,
    input  wire logic        smiact_n,
    output logic             brdy_n,
    output logic             ken_n,
    // to the decoder and registers
    output logic [31:0]      mem_addr,
    output logic             mem_we,
    output logic             mem_code,
    output logic             smiact,
    input  wire logic        mem_to_dram,
    input  wire logic [2:0]  mem_row,
    input  wire logic        mem_cacheable,
    output logic             io_req,
    output logic             io_we,
    output logic [15:0]      io_addr,
    output logic [7:0]       io_wdata,
    input  wire logic        io_claim,
    input  wire logic [7:0]  io_rdata,
    input  wire logic        cfg_fwd,
    input  wire logic [31:0] cfg_ad,
    // DRAM controller
    output logic             dram_req,
    output logic             dram_we,
    output logic             dram_code,
    output logic             dram_alloc,     // the transfer starts a line fill
    output logic [31:2]      dram_addr,
    output logic [2:0]       dram_row,
    output logic [3:0]       dram_be,
    input  wire logic        dram_done,
    // HD: the SRAMs are still driving a hit; they are writing a line back
    input  wire logic        hit_hold,
    input  wire logic        wb_busy,
    output logic             hd_mem,     // HSTB#: the data read from DRAM
    // BOFF#: the processor lets go of HD while a line is written back for a
    // PCI master, and runs its cycle again afterwards
    input  wire logic        wb_pci,
    output logic             boff_n,
    output logic             backed_off, // it is not driving HD
    // second level cache flush
    output logic             flush_req,
    input  wire logic        flush_done,
    // PCI master
    output logic             pci_req,
    output logic [3:0]       pci_cmd,    // C/BE# of the address phase
    output logic [31:0]      pci_ad,
    output logic [3:0]       pci_be,     // active high
    input  wire logic        pci_done,
    input  wire logic        pci_mabort,
    input  wire logic        pci_tabort,
    // HSTB# for a PCI read: the 82423TX drives the data it took from AD
    output logic             hd_take,
    // processor cache invalidation
    input  wire logic        snoop_req,
    input  wire logic [31:4] snoop_addr,
    output logic             snoop_done,
    output logic             ahold,
    output logic             eads_n,
    output logic [31:4]      a_o,
    output logic             a_oe,
    // events
    output logic             ev_master_abort,
    output logic             ev_target_abort,
    output logic             ev_shutdown
);
    localparam logic [3:0] CmdInta = 4'h0, CmdSpecial = 4'h1, CmdIoRead = 4'h2,
                           CmdIoWrite = 4'h3, CmdMemRead = 4'h6,
                           CmdMemWrite = 4'h7, CmdCfgRead = 4'hA,
                           CmdCfgWrite = 4'hB;

    typedef enum logic [2:0] {
        StIdle, StDecode, StRegs, StDram, StPci, StFlush, StReady, StNext
    } state_e;
    state_e state_q;

    logic        mio_q, dc_q, wr_q, smm_q;
    logic [31:2] a_q;
    logic [3:0]  be_q;
    logic [31:0] data_q;
    logic [1:0]  lane_q;

    // Only a write drives HD (the data bus of a special cycle is taken to be
    // floated, as the repository's Intel486 does): one under way, or one whose
    // ADS# is here now. From BOFF# until the ADS# of the rerun, the cycle goes
    // no further than it already has: no data is taken and no BRDY# given. A
    // request already made with its data goes on.
    logic writing;
    assign writing = state_q != StIdle ? wr_q && !is_special
                     : !ads_n && w_r_n && (m_io_n || d_c_n);
    assign boff_n  = !(wb_pci && (writing || backed_off));
    always_ff @(posedge clk) begin
        if (!rst_n) backed_off <= 1'b0;
        else if (!boff_n) backed_off <= 1'b1;
        else if (!ads_n) backed_off <= 1'b0;
    end

    logic is_mem, is_io, is_inta, is_special, fill;
    assign is_mem     = mio_q;
    assign is_io      = !mio_q && dc_q;
    assign is_inta    = !mio_q && !dc_q && !wr_q;
    assign is_special = !mio_q && !dc_q && wr_q;

    assign mem_addr = {a_q, 2'b00};
    assign mem_we   = wr_q;
    assign mem_code = !dc_q;
    assign smiact   = smm_q;

    // A cacheable read returns all four bytes whatever the byte enables say.
    assign fill = mem_cacheable && !wr_q;
    assign ken_n = !(state_q != StIdle && is_mem && !wr_q && mem_cacheable);

    // Lowest enabled byte, and whether it is the only one.
    logic [1:0] low;
    logic       single;
    assign low = be_q[0] ? 2'd0 : be_q[1] ? 2'd1 : be_q[2] ? 2'd2 : 2'd3;
    assign single = be_q == (4'b0001 << low);

    // The I/O port: decode in StDecode (dword, or the byte for a byte access),
    // then one register byte per clock. The CF8h-CFAh registers answer only
    // byte accesses (ASSUMPTION A9).
    logic window_hit, port_hit;
    assign window_hit = io_claim && a_q[15:12] == 4'hC;
    assign port_hit   = io_claim && !window_hit && single;
    assign io_req = (state_q == StDecode && is_io && !backed_off)
                    || (state_q == StRegs && be_q[lane_q]);
    assign io_we = state_q == StRegs && wr_q;
    assign io_addr = {a_q[15:2], state_q == StRegs ? lane_q
                                 : single ? low : 2'b00};
    assign io_wdata = data_q[{lane_q, 3'b000} +: 8];

    // While backed off the arbiter is the PCI master's: not yet granted
    assign dram_req   = state_q == StDram && !backed_off;
    assign dram_we    = wr_q;
    assign dram_code  = !dc_q;
    assign dram_alloc = fill;
    assign flush_req  = state_q == StFlush;
    // Flush: special cycle with BE# = 1101b, A2 = 0 (table 10-9).
    logic is_flush;
    assign is_flush = is_special && be_q == 4'b0010 && !a_q[2];
    assign dram_addr  = a_q;
    assign dram_row   = mem_row;
    assign dram_be    = fill ? 4'hF : be_q;

    logic [3:0]  cmd_q;
    logic [31:0] pci_ad_q;
    logic        pci_data_q;               // the data on HD comes from PCI
    assign pci_req   = state_q == StPci;
    assign pci_cmd   = cmd_q;
    assign pci_ad    = pci_ad_q;
    assign pci_be    = be_q;
    logic        mem_data_q;               // the data on HD is memory's
    logic        wait_hd;                  // for HD to be free
    assign wait_hd = wb_busy && (pci_data_q || mem_data_q && !hit_hold);
    // with BRDY#
    assign hd_take = !brdy_n && pci_data_q;
    assign hd_mem  = !brdy_n && mem_data_q && !hit_hold;

    // A special cycle that ends in master abort is not an error (82434LX
    // 3.2.5).
    assign ev_master_abort = pci_req && pci_done && pci_mabort
                             && cmd_q != CmdSpecial;
    assign ev_target_abort = pci_req && pci_done && pci_tabort;
    // Shutdown: special cycle with BE# = 1110b, A2 = 0.
    assign ev_shutdown = state_q == StDecode && is_special
                         && be_q == 4'b0001 && !a_q[2];

    // Invalidation (Intel486 data sheet, AHOLD and EADS#): one clock of AHOLD
    // for the CPU to let go of the address, then the address with EADS#. It may
    // start between cycles or while a cycle waits for PCI, which a PCI master
    // may hold up; never inside a transfer of cacheable data.
    typedef enum logic [1:0] {SnOff, SnHold, SnStrobe} snoop_e;
    snoop_e snoop_q;
    assign ahold      = snoop_q != SnOff;
    assign a_oe       = snoop_q == SnStrobe;
    assign eads_n     = snoop_q != SnStrobe;
    assign a_o        = snoop_addr;
    assign snoop_done = snoop_q == SnStrobe;

    always_ff @(posedge clk) begin
        if (!rst_n) snoop_q <= SnOff;
        else unique case (snoop_q)
            SnOff: if (snoop_req && (state_q == StIdle || state_q == StPci
                                || state_q == StFlush))
                snoop_q <= SnHold;
            SnHold: snoop_q <= SnStrobe;
            default: snoop_q <= SnOff;
        endcase
    end

    logic stalled;                        // BRDY# would not be seen
    assign stalled = !boff_n || backed_off;
    assign brdy_n  = state_q != StReady || wait_hd || stalled;
    assign d_o = data_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= StIdle;
            mio_q <= 1'b0; dc_q <= 1'b0; wr_q <= 1'b0; smm_q <= 1'b0;
            a_q <= '0; be_q <= '0; data_q <= '0; lane_q <= '0;
            cmd_q <= '0; pci_ad_q <= '0; pci_data_q <= 1'b0;
            mem_data_q <= 1'b0;
        end else begin
            unique case (state_q)
                StIdle: if (!ads_n) begin
                    mio_q <= m_io_n; dc_q <= d_c_n; wr_q <= w_r_n;
                    smm_q <= !smiact_n; a_q <= a; be_q <= ~be_n;
                    state_q <= StDecode;
                end
                // The address is floated during AHOLD: wait for it.
                // backed off between transfers: the rest comes with an ADS#
                StNext: if (!boff_n) state_q <= StIdle;
                else if (!ahold) begin      // next transfer of the cycle
                    a_q <= a; be_q <= ~be_n;
                    state_q <= StDecode;
                end
                StDecode: if (!backed_off) begin   // HD is sampled here
                    lane_q <= '0;
                    pci_data_q <= 1'b0;
                    mem_data_q <= 1'b0;
                    data_q <= wr_q ? d_i : 32'h0;
                    if (is_mem) begin
                        cmd_q <= wr_q ? CmdMemWrite : CmdMemRead;
                        pci_ad_q <= {a_q, 2'b00};
                        state_q <= mem_to_dram ? StDram : StPci;
                    end else if (is_io) begin
                        if (cfg_fwd) begin
                            cmd_q <= wr_q ? CmdCfgWrite : CmdCfgRead;
                            pci_ad_q <= cfg_ad;
                            state_q <= StPci;
                        end else if (window_hit || port_hit) begin
                            state_q <= StRegs;
                        end else begin
                            cmd_q <= wr_q ? CmdIoWrite : CmdIoRead;
                            pci_ad_q <= {16'h0, a_q[15:2], low};
                            state_q <= StPci;
                        end
                    end else if (is_inta) begin
                        // The CPU runs two cycles, A2 set in the first; PCI
                        // needs one (ASSUMPTION A8).
                        cmd_q <= CmdInta;
                        pci_ad_q <= 32'h0;
                        state_q <= a_q[2] ? StReady : StPci;
                    end else if (ev_shutdown) begin
                        cmd_q <= CmdSpecial;
                        pci_ad_q <= 32'h0;
                        data_q <= 32'h0000_0000;  // PCI shutdown message
                        state_q <= StPci;
                    end else if (is_flush) begin
                        state_q <= StFlush;
                    end else begin
                        state_q <= StReady;       // halt, write back, stop grant
                    end
                end
                StRegs: begin
                    if (!wr_q && be_q[lane_q])
                        data_q[{lane_q, 3'b000} +: 8] <= io_rdata;
                    lane_q <= lane_q + 2'd1;
                    if (lane_q == 2'd3) state_q <= StReady;
                end
                StDram: if (dram_done && dram_req) begin
                    mem_data_q <= !wr_q;
                    state_q <= StReady;
                end
                StPci: if (pci_done) begin
                    // all ones are made here; data is the 82423TX's
                    if (!wr_q) begin
                        data_q <= 32'hFFFF_FFFF;
                        pci_data_q <= !pci_mabort && !pci_tabort;
                    end
                    state_q <= StReady;
                end
                StFlush: if (flush_done) state_q <= StReady;
                StReady: if (!brdy_n) state_q <= blast_n ? StNext : StIdle;
                default: state_q <= StIdle;
            endcase
        end
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // EADS# only with the address driven, a clock after AHOLD
        if (!eads_n) assert (a_oe && ahold && $past(ahold) && $past(eads_n));
    end

    always_comb if (rst_n) begin
        assert (!(dram_req && pci_req));
        if (!ken_n) assert (is_mem && !wr_q);
        if (state_q == StDram)
            assert (is_mem && mem_to_dram && (!fill || dram_be == 4'hF));
        if (io_we) assert (is_io && wr_q);
        if (hd_take) assert (!brdy_n && !wr_q);
        if (hd_mem) assert (!brdy_n && !wr_q && !hd_take);
        if (mem_data_q && state_q != StIdle && state_q != StNext
            && state_q != StDecode) assert (state_q == StReady && !wr_q);
        // one source: both flags are cleared in StDecode, and a cycle then goes
        // to DRAM or to PCI
        assert (!(mem_data_q && pci_data_q));
        if (state_q == StDram || state_q == StPci)
            assert (!mem_data_q && !pci_data_q);
        // the flag is set only as a PCI read finishes, and cleared in StDecode
        if (pci_data_q && state_q != StIdle && state_q != StNext
            && state_q != StDecode) assert (state_q == StReady && !wr_q);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // One clock of BRDY# per transfer
        if ($past(!brdy_n)) assert (brdy_n);
        // A request stays, unchanged, until it is done
        // no BRDY# from BOFF# to the rerun's ADS#
        if (stalled) assert (brdy_n);
        if ($past(!boff_n)) assert (backed_off);
        if (backed_off) assert (!dram_req);
        // nothing is decoded from a data bus the processor has let go of
        if (backed_off && state_q == StDecode) assert (!io_req);
        if ($past(dram_req && !dram_done) && !backed_off)
            assert (dram_req && $stable({dram_we, dram_code, dram_addr, dram_row,
                                         dram_be}));
        if ($past(flush_req && !flush_done)) assert (flush_req);
        if ($past(pci_req && !pci_done))
            assert (pci_req && $stable({pci_cmd, pci_ad, pci_be}));
        // No new cycle is sampled in the middle of one
        if ($past(state_q != StIdle && state_q != StNext))
            assert ($stable({a_q, be_q, mio_q, dc_q, wr_q}));
        cover (!brdy_n && !ken_n && !blast_n);
        cover (pci_req && pci_cmd == CmdCfgWrite && pci_done);
        cover (!brdy_n && is_io && window_hit);
        cover (ev_shutdown);
        cover (!brdy_n && $past(backed_off, 3));
    end
`endif
endmodule
