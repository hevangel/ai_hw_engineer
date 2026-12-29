`timescale 1ns/1ps
// Second level cache controller of the 82424TX: direct mapped, 64 to 512 KB,
// 16 byte lines, write-through or write-back, a 9 bit tag with a valid bit and
// a separate dirty bit in external SRAM. It sits in front of the memory posting
// buffer. The data SRAMs are on HD: the processor writes them and reads them
// there, a line filled comes from the 82423TX's memory read register and a
// line written back goes into its memory post buffer, so this block has no data
// path. A PCI master never takes data from or puts data into the SRAMs: a dirty line it hits is written back first,
// and a line it writes is invalidated.
// ASSUMPTION: A16-A19 (spec): organisation, when lines are allocated, PCI
// accesses, the flush walk and the SRAM timing.
module cdc_l2 (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // register 52h: size 7:6, present 5, fast 2, write-back 1, enable 0
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire logic [7:0]  scc,
    /* verilator lint_on UNUSEDSIGNAL */
    // requests, held until done
    input  wire logic        req,
    input  wire logic        we,
    input  wire logic        code,
    input  wire logic        alloc,        // a line fill of the processor
    input  wire logic        thru,         // a PCI master: not cached
    input  wire logic [31:2] addr,
    input  wire logic [2:0]  row,
    input  wire logic [3:0]  be,
    output logic             done,
    // the processor's flush special cycle, held until flush_done
    input  wire logic        flush_req,
    output logic             flush_done,
    // DRAM controller
    output logic             m_req,
    output logic             m_thru,       // the access is the PCI master's
    output logic             m_we,
    output logic             m_code,
    output logic [31:2]      m_addr,
    output logic [2:0]       m_row,
    output logic [3:0]       m_be,
    input  wire logic        m_done,
    // HD
    output logic             hd_mem,       // the 82423TX drives the data read
    output logic             hit_hold,     // the SRAMs stay on HD after a hit
    output logic             wb_busy,      // the SRAMs drive a line written back
    // a line is, or is about to be, written back for a PCI master: it starts a
    // clock before the SRAMs drive HD, for BOFF#
    output logic             wb_pci,
    // decoder, for the address of a line written back
    output logic [31:0]      v_addr,
    input  wire logic        v_ok,
    input  wire logic [2:0]  v_row,
    // SRAMs: asynchronous read, written at the clock edge while WE# is low
    output logic [18:4]      c_idx,
    output logic [3:2]       c_dw,
    output logic [3:0]       cwe_n,
    output logic             coe_n,
    output logic [8:0]       ta_o,
    input  wire logic [8:0]  ta_i,
    output logic             valid_o,
    input  wire logic        valid_i,
    output logic             twe_n,
    output logic             dirty_o,
    input  wire logic        dirty_i,
    output logic             dwe_n
);
    typedef enum logic [3:0] {
        LIdle, LWait, LLook, LThru, LWbRd, LWbWr, LFill, LTag, LFlLook, LInval,
        LPurge, LBack
    } state_e;
    state_e      state_q;
    logic [1:0]  word_q;
    logic [8:0]  vtag_q;
    logic [14:0] idx_q;                  // of the last hit
    logic [1:0]  dw_q;
    logic [14:0] walk_q;
    logic        flushing_q;

    logic       enable, wback, fast, present;
    logic [1:0] size;
    assign enable  = scc[0];
    assign wback   = scc[1];
    assign fast    = scc[2];
    assign present = scc[5];
    assign size    = scc[7:6];

    // Index A[15+size:4], tag the nine bits above; higher addresses, and
    // SMRAM at A0000-BFFFF, are not cached.
    logic [14:0] mask, idx;
    logic [31:0] req_addr, above;
    logic [8:0]  tag;
    logic        in_range, active, walking, hit;
    assign mask     = {size == 2'd3, size >= 2'd2, size >= 2'd1, 12'hFFF};
    assign req_addr = {addr, 2'b00};
    assign above    = req_addr >> (5'd16 + 5'(size));
    assign tag      = above[8:0];
    assign in_range = above[31:9] == '0 && addr[31:17] != 15'h0005;
    assign active   = present && enable && in_range;
    assign walking  = state_q == LFlLook || state_q == LInval || flushing_q;
    assign idx      = walking ? walk_q & mask : addr[18:4] & mask;
    assign hit      = valid_i && ta_i == tag;

    // The line now in the indexed entry.
    logic [8:0] vtag;
    assign vtag   = state_q == LLook || state_q == LFlLook ? ta_i : vtag_q;
    assign v_addr = (32'(vtag) << (5'd16 + 5'(size))) | {13'h0, idx, 4'h0};
    logic victim;                        // must be written back before reuse
    assign victim = valid_i && dirty_i && wback && v_ok;

    logic last_line, rd_hit, wr_hit, wr_local;
    assign last_line = (walk_q & mask) == mask;
    assign rd_hit    = state_q == LLook && hit && !we && !thru;
    assign wr_hit    = state_q == LLook && hit && we && !thru;
    assign wr_local  = wr_hit && wback;

    assign wb_busy = state_q == LWbRd || state_q == LWbWr;
    assign hd_mem  = state_q == LFill && m_done;
    assign wb_pci  = state_q == LBack || wb_busy && thru && !flushing_q;
    assign c_idx = hit_hold ? idx_q : idx;
    assign c_dw  = hit_hold ? dw_q
                   : wb_busy || state_q == LFill ? word_q : addr[3:2];
    assign coe_n = !(wb_busy || hit_hold || (state_q == LLook && !we && !thru));
    assign cwe_n = wr_hit ? ~be : state_q == LFill && m_done ? 4'h0 : 4'hF;

    assign ta_o    = tag;
    assign valid_o = state_q == LTag;
    assign twe_n   = !(state_q == LTag || state_q == LInval || state_q == LPurge
                       || (state_q == LFlLook && !victim));
    assign dirty_o = wr_local;
    assign dwe_n   = !(wr_local || state_q == LTag);

    // While HD still has a hit's data, no processor request starts.
    logic go;
    assign go = req && (thru || !hit_hold);
    logic pass;                          // the request goes straight to DRAM
    assign pass = state_q == LThru || (state_q == LIdle && go && !active);

    assign m_req   = pass || state_q == LWbWr || state_q == LFill;
    assign m_thru  = pass && thru;
    assign m_we    = state_q == LWbWr || (pass && we);
    assign m_code  = code && state_q != LWbWr;
    assign m_addr  = state_q == LWbWr ? {v_addr[31:4], word_q}
                     : state_q == LFill ? {addr[31:4], word_q} : addr;
    assign m_row   = state_q == LWbWr ? v_row : row;
    assign m_be    = pass ? be : 4'hF;

    assign done  = (pass && m_done) || rd_hit || wr_local;

    assign flush_done = flush_req
        && ((state_q == LIdle && !present)
            || ((state_q == LInval || (state_q == LFlLook && !victim))
                && last_line));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= LIdle; word_q <= '0; vtag_q <= '0;
            hit_hold <= 1'b0; idx_q <= '0; dw_q <= '0;
            walk_q <= '0; flushing_q <= 1'b0;
        end else begin
            hit_hold <= rd_hit;
            if (rd_hit) begin idx_q <= idx; dw_q <= addr[3:2]; end
            unique case (state_q)
                LIdle: if (go) begin
                    if (!active) state_q <= m_done ? LIdle : LThru;
                    else state_q <= fast ? LLook : LWait;
                end else if (flush_req && present) begin
                    state_q <= LFlLook;
                end
                LWait: state_q <= LLook;
                LLook: begin
                    word_q <= '0;
                    vtag_q <= ta_i;
                    if (thru) begin           // a PCI master
                        if (hit && victim) state_q <= LBack;
                        else state_q <= hit && we ? LPurge : LThru;
                    end else if (hit) state_q <= !we || wr_local ? LIdle : LThru;
                    else if (we || !alloc) state_q <= LThru;
                    else state_q <= victim ? LWbRd : LFill;
                end
                LThru: if (m_done) state_q <= LIdle;
                LWbRd: state_q <= LWbWr;     // the SRAMs' access time
                LWbWr: if (m_done) begin
                    word_q <= word_q + 2'd1;
                    if (word_q != 2'd3) state_q <= LWbRd;
                    // written back for a PCI master: clean, then look again
                    else state_q <= flushing_q ? LInval : thru ? LTag : LFill;
                end
                LFill: if (m_done) begin
                    word_q <= word_q + 2'd1;
                    if (word_q == 2'd3) state_q <= LTag;
                end
                LTag: state_q <= LLook;      // and hit
                LPurge: state_q <= LThru;
                LBack: state_q <= LWbRd;     // the processor lets go of HD
                LFlLook: begin
                    word_q <= '0;
                    vtag_q <= ta_i;
                    if (victim) begin
                        flushing_q <= 1'b1;
                        state_q <= LWbRd;
                    end else begin
                        walk_q <= last_line ? '0 : walk_q + 15'd1;
                        state_q <= LIdle;    // a PCI master may come between
                    end
                end
                LInval: begin
                    flushing_q <= 1'b0;
                    walk_q <= last_line ? '0 : walk_q + 15'd1;
                    state_q <= LIdle;
                end
                default: state_q <= LIdle;
            endcase
        end
    end

`ifdef FORMAL
    // Coherence of one dword, any one: the SRAM entry it maps to and its DRAM
    // word are followed exactly; everything else is free. The cache is on, its
    // policy fixed, and it starts invalid.
    (* anyconst *) logic [31:2] f_w;
    (* anyconst *) logic [7:0]  f_scc;
    (* anyconst *) logic [31:0] f_init;
    logic [31:0] f_ref, f_dram, f_data;       // last written; DRAM; SRAM
    // the data outside this block: the processor's on HD, the PCI master's in
    // the 82423TX, the word read from DRAM, and HD itself
    (* anyseq *) logic [31:0] f_cpu, f_pci, f_md, f_sram;
    logic [31:0] cd_i, wdata, f_hd;
    assign cd_i  = f_sram;
    assign wdata = thru ? f_pci : f_cpu;
    assign f_hd  = !coe_n ? cd_i : hd_mem ? f_md : f_cpu;
    logic [8:0]  f_tag;                       // the entry's tag, valid, dirty
    logic        f_valid, f_dirty, f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    logic [1:0]  f_size;
    logic [14:0] f_mask, f_idx;
    logic [31:0] f_above;
    logic [8:0]  f_wtag;
    assign f_size  = f_scc[7:6];
    assign f_mask  = {f_size == 2'd3, f_size >= 2'd2, f_size >= 2'd1, 12'hFFF};
    assign f_idx   = f_w[18:4] & f_mask;
    assign f_above = {f_w, 2'b00} >> (5'd16 + 5'(f_size));
    assign f_wtag  = f_above[8:0];

    function automatic logic [31:0] f_merge(input logic [31:0] old, neu,
                                            input logic [3:0] en);
        for (int i = 0; i < 4; i++)
            f_merge[8*i +: 8] = en[i] ? neu[8*i +: 8] : old[8*i +: 8];
    endfunction

    logic f_at, f_res, f_mine, f_line;
    assign f_at   = idx == f_idx;                         // entry indexed
    assign f_res  = f_valid && f_tag == f_wtag;           // the line is in it
    assign f_mine = addr == f_w;                          // the request's dword
    assign f_line = addr[31:4] == f_w[31:4];

    logic f_started = 1'b0;               // one reset, at the start
    always_ff @(posedge clk) f_started <= 1'b1;

    always_comb begin
        assume (rst_n == f_started);
        assume (f_scc[5] && f_scc[0] && scc == f_scc);
        assume (f_above[31:9] == '0 && f_w[31:17] != 15'h0005);
        if (f_at) assume (ta_i == f_tag && valid_i == f_valid
                          && dirty_i == f_dirty);
        if (f_at && c_dw == f_w[3:2]) assume (cd_i == f_data);
        if (m_req && m_addr == f_w) assume (f_md == f_dram);
        if (v_addr[31:4] == f_w[31:4]) assume (v_ok);
        if (!m_req) assume (!m_done);
        if (alloc) assume (!we && !thru);
        // a flush is the processor's cycle: only PCI asks meanwhile
        if (flush_req && req) assume (thru);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            f_ref <= f_init; f_dram <= f_init; f_valid <= 1'b0;
        end else begin
            if (f_at) begin
                if (!twe_n) begin f_tag <= ta_o; f_valid <= valid_o; end
                if (!dwe_n) f_dirty <= dirty_o;
                if (c_dw == f_w[3:2]) f_data <= f_merge(f_data, f_hd, ~cwe_n);
            end
            if (m_done && m_we && m_addr == f_w)
                f_dram <= f_merge(f_dram, m_thru ? f_pci : f_hd, m_be);
            if (done && we && f_mine) f_ref <= f_merge(f_ref, wdata, be);
        end
    end

    // Requests are held until done.
    always_ff @(posedge clk) if (f_past && rst_n) begin
        if ($past(req && !done))
            assume (req && $stable({we, code, alloc, thru, addr, row, be,
                                    wdata}));
        if ($past(flush_req && !flush_done)) assume (flush_req);
    end

    // the SRAMs stay on HD, at the same word, the clock after a hit
    always_ff @(posedge clk) if (f_past && rst_n) begin
        if ($past(rd_hit)) assert (!coe_n && $stable({c_idx, c_dw}));
        // a write back for a PCI master is announced a clock ahead
        if (wb_busy && !$past(wb_busy) && thru && !flushing_q)
            assert ($past(wb_pci));
    end

    logic f_wb, f_filling, f_wrthru;
    assign f_wb      = state_q == LWbRd || state_q == LWbWr
                       || state_q == LBack;
    assign f_filling = state_q == LFill || state_q == LTag;
    assign f_wrthru  = state_q == LThru && we && f_mine;

    always_comb if (rst_n) begin
        // the property: a read returns what was last written
        if (done && !we && f_mine)
            assert ((rd_hit ? f_hd : f_md) == f_ref);
        // one driver of HD, and the data of a write stays while it is taken
        if (hd_mem) assert (coe_n);
        if (m_req && m_we && !m_thru && !wb_busy) assert (coe_n);
        if (wb_busy) assert (!coe_n);
        if (wb_busy && thru && !flushing_q) assert (wb_pci);
        if (wb_pci) assert (thru && !flushing_q);

        // what must hold for that
        assert (state_q <= LBack);
        if (state_q == LBack) assert (req && thru && active && !flushing_q);
        if (!f_res) assert (f_dram == f_ref);
        if (f_res && !(f_filling && f_at)) begin
            assert (f_data == (f_wrthru ? f_merge(f_ref, wdata, be) : f_ref));
            assert (f_dirty && f_scc[1] || f_dram == f_ref);
        end
        if (state_q == LWait || state_q == LLook) assert (req && active);
        if (state_q == LThru) assert (req);
        // past the cache only when the dword is not in it, or for a PCI read
        // of a line that memory agrees with
        if (state_q == LThru && f_mine && !we && f_res)
            assert (thru && f_dram == f_ref);
        if (f_wrthru && f_res) assert (!thru && !wback);
        if (state_q == LPurge) assert (req && we && thru && active);
        if (state_q == LPurge && f_at && f_line) assert (f_dram == f_ref);
        // a PCI master never writes the data SRAMs
        if (state_q != LFill && state_q != LLook) assert (cwe_n == 4'hF);
        if (thru && state_q == LLook) assert (cwe_n == 4'hF && !done);
        if (flushing_q) assert (flush_req && (f_wb || state_q == LInval));
        if (state_q == LInval) assert (flushing_q);
        if (state_q == LFlLook) assert (!flushing_q);
        if ((f_wb || f_filling) && !flushing_q)
            assert (req && active && (thru || (!we && alloc)));
        if (f_filling && !flushing_q && f_at) begin
            assert (f_dram == f_ref);
            if (f_line) begin
                if (state_q == LTag || word_q > f_w[3:2]) assert (f_data == f_ref);
            end
        end
        if (f_wb && f_at) begin
            assert (f_valid && f_tag == vtag_q);
            if (!flushing_q) assert (thru == (vtag_q == tag));
            if (vtag_q == f_wtag) begin
                if (word_q > f_w[3:2]) assert (f_dram == f_ref);
                else assert (f_dirty && wback && f_data == f_ref);
                if (state_q == LWbWr && word_q == f_w[3:2])
                    assert (f_hd == f_ref);
            end
        end
        if (state_q == LInval && f_at) assert (f_dram == f_ref);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        cover (done && !we && f_mine && state_q == LLook && f_dirty);
        cover (done && we && f_mine && state_q == LLook);
        cover (state_q == LWbWr && m_done && m_addr == f_w);
        cover (state_q == LInval && f_at);    // a flush wrote a line back
        cover (state_q == LWbWr && thru && !flushing_q);
        cover (state_q == LPurge && f_at);
    end
`endif
endmodule
