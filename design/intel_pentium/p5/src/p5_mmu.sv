// Linear to physical translation and data bus sequencing for p5_core.
// Intel 241430-004 chapter 11: two-level 4 KiB paging through CR3, the page
// directory and page tables; 4 MiB pages when CR4.PSE=1 and PDE.PS=1;
// user/supervisor and read/write checks combined over both levels; CR0.WP
// applies to supervisor writes. A fault returns the #PF error code
// (bit 0 P, bit 1 W/R, bit 2 U/S) and the linear address for CR2. PCD and PWT of the entry used
// accompany each access (241428-003 ch. 3).
//
// ASSUMPTION (reference: QEMU/Unicorn 2.1.4 get_physical_address):
//  * PDE.A is set when the PDE is found present, before the PTE is read;
//    PTE.A (and PTE.D on a write) only after the permission check passes.
//    For a 4 MiB page, PDE.A and PDE.D follow the permission check.
//  * Accessed/Dirty updates are full dword writes of the entry.
//  * The TLB holds combined rights; a write through an entry with D clear
//    walks again so that D is set. CR3, CR0.PG/WP and CR4 writes flush it;
//    INVLPG removes one page.
//  * A data access crossing a page boundary checks the first page, then
//    the second (CR2 = the second page's first byte), before any transfer,
//    then moves one byte per bus cycle (mem_split). Without paging it is a
//    single transfer, as before.
// The TLBs are those of 241428-003 sec. 3.7.2: code 32 entries, data 64
// entries for 4 KiB pages and 8 for 4 MiB pages, each with four ways.
// Transfer size flags are cumulative: mem_word for 2 or more bytes,
// mem_dword for 4 or more, mem_qword for 8 (x87 operands).
// Page-walk cycles drive mem_walk; the replay bench serves them from its
// memory image and does not compare them (tb/README_paging_reference.md).
// Page offsets of CR3, the flush address and the entries are not used.
/* verilator lint_off UNUSEDSIGNAL */
module p5_mmu import p5_pkg::*; (
    input  logic clk, rst_n,
    input  logic pg, wp, pse,
    input  logic [31:0] cr3,
    input  logic flush_all, flush_page,
    input  logic [31:0] flush_addr,
    // data access
    input  logic req, req_write, req_user, req_probe, req_lock,
    input  logic req_desc,                 // access byte: set A or change B, one locked RMW
    output logic lock_open,
    input  logic [1:0] req_size,           // 0 byte, 1 word, 2 dword, 3 qword (x87)
    input  logic [31:0] req_lin,
    input  logic [63:0] req_data,
    input  logic [31:0] req_last,          // probe: last linear byte
    output logic done, fault,
    output logic [63:0] rdata,
    output logic [31:0] fault_lin,
    output logic [2:0] fault_code,
    // code translation for the fetch unit
    input  logic code_req, code_user, code_allow,
    input  logic [19:0] code_vpn,
    output logic code_ok, code_fault,
    output logic [19:0] code_ppn,
    output logic code_pcd, code_pwt,
    output logic [2:0] code_fault_code,
    // pipe lookups: a usable translation, or the sequencer takes over
    input  logic [1:0][31:0] pipe_lin,
    input  logic pipe_user,
    input  logic [1:0] pipe_write,
    input  logic [1:0] pipe_use,           // the access is made in this clock
    output logic [1:0] pipe_ok, pipe_pcd, pipe_pwt,
    output logic [1:0][31:0] pipe_phys,
    output logic miss_data, miss_code,     // a walk starts (performance events)
    // data bus
    output logic mem_clean,                // write back and invalidate the line, no transfer
    output logic mem_valid, mem_write, mem_word, mem_dword, mem_qword, mem_lock, mem_walk,
    output logic mem_split, mem_pcd, mem_pwt,
    output logic [2:0] mem_split_index,
    output logic [3:0] mem_split_bytes,
    output logic [31:0] mem_addr,
    output logic [63:0] mem_out,
    input  logic mem_ready,
    input  logic [63:0] mem_in
);
    // ---------------- TLB ----------------
    // Data ports: 0 and 1 first and last byte of the sequencer's request, 2 U,
    // 3 V. The sequencer and the pipes do not run together, so the hardware
    // needs two.
    logic [3:0][19:0] dvpn;
    logic [3:0] duse, shit, lhit, dhit;
    tlb_t [3:0] sent, lent, dent;
    logic chit;
    tlb_t cent;
    // The walk's result is written one clock after its last bus cycle.
    logic fill_v, fill_code, fill_big, stale;
    logic [19:0] fill_vpn;
    tlb_t fill_e;
    // A page has one size at a time: a fill removes its other-sized entry.
    logic fill_c, fill_s, fill_l;
    assign fill_c = fill_v && fill_code;
    assign fill_s = fill_v && !fill_code && !fill_big;
    assign fill_l = fill_v && !fill_code && fill_big;
    p5_tlb #(.SETS(8)) tlb_code (.clk, .rst_n, .flush_all, .flush_page, .flush_vpn(flush_addr[31:12]),
        .fill(fill_c), .part4m(fill_big), .fill_vpn, .fill_entry(fill_e),
        .vpn(code_vpn), .used(code_req), .hit(chit), .entry(cent));
    p5_tlb #(.SETS(16), .PORTS(4)) tlb_data (.clk, .rst_n, .flush_all, .flush_page(flush_page || fill_l),
        .flush_vpn(flush_page ? flush_addr[31:12] : fill_vpn), .fill(fill_s), .part4m(1'b0), .fill_vpn, .fill_entry(fill_e),
        .vpn(dvpn), .used(duse), .hit(shit), .entry(sent));
    p5_tlb #(.SETS(2), .LARGE(1), .PORTS(4)) tlb_data4m (.clk, .rst_n, .flush_all, .flush_page(flush_page || fill_s),
        .flush_vpn(flush_page ? flush_addr[31:12] : fill_vpn), .fill(fill_l), .part4m(1'b1), .fill_vpn, .fill_entry(fill_e),
        .vpn(dvpn), .used(duse), .hit(lhit), .entry(lent));
    assign dhit = shit | lhit;
    assign dent = {shit[3] ? sent[3] : lent[3], shit[2] ? sent[2] : lent[2],
                   shit[1] ? sent[1] : lent[1], shit[0] ? sent[0] : lent[0]};

    function automatic logic rights_ok(input logic u, input logic w, input logic user, input logic write);
        rights_ok = !(user && !u) && !(write && !w && (user || wp));
    endfunction

    // ---------------- sequencer ----------------
    typedef enum logic [3:0] {IDLE, PDE, PDE_WR, PTE, PTE_WR, FILL, XFER, SPLIT, DONE, FAULT,
                              PDE_RL, PTE_RL, DESC_RD, CLEAN0, CLEAN1} state_t;
    state_t state;
    logic walk_code;                 // the walk serves the fetch unit
    logic [19:0] wvpn;
    logic wwrite, wuser;
    logic [31:0] pde, pte;
    logic [1:0] phase;               // crossing access: 0 first page, 1 second page
    logic [19:0] ppn0, ppn1;
    logic cd0, wt0, cd1, wt1;        // PCD and PWT of the pages
    logic [3:0] bytes, bi;
    logic crossing;
    logic [31:0] lin_last;
    logic [63:0] acc;

    assign bytes = req_size == 0 ? 4'd1 : req_size == 1 ? 4'd2 : req_size == 2 ? 4'd4 : 4'd8;
    assign lin_last = req_probe ? req_last : req_lin + {28'b0, bytes} - 32'd1;
    assign crossing = req_lin[31:12] != lin_last[31:12];

    // Lookups for the data request (both pages), the code fetch and the pipes.
    assign dvpn = {pipe_lin[1][31:12], pipe_lin[0][31:12], lin_last[31:12], req_lin[31:12]};
    assign duse = {pipe_use, {2{pg && req && state == IDLE}}};
    logic hit0, hit1, hok0, hok1, cok, hwr0, hwr1;
    assign hit0 = pg && dhit[0];
    assign hit1 = pg && dhit[1];
    assign hok0 = hit0 && rights_ok(dent[0].u, dent[0].w, req_user, req_write);
    assign hok1 = hit1 && rights_ok(dent[1].u, dent[1].w, req_user, req_write);
    assign hwr0 = hit0 && rights_ok(dent[0].u, dent[0].w, req_user, 1'b1);
    assign hwr1 = hit1 && rights_ok(dent[1].u, dent[1].w, req_user, 1'b1);
    assign cok = chit && rights_ok(cent.u, 1'b1, code_user, 1'b0);
    assign code_pcd = pg && chit && cent.cd;
    assign code_pwt = pg && chit && cent.wt;
    always_comb
        for (int p = 0; p < 2; p++) begin
            pipe_ok[p] = !pg;
            pipe_phys[p] = pipe_lin[p];
            pipe_pcd[p] = 0;
            pipe_pwt[p] = 0;
            if (pg && dhit[2+p]) begin
                pipe_ok[p] = rights_ok(dent[2+p].u, dent[2+p].w, pipe_user, pipe_write[p]) && (!pipe_write[p] || dent[2+p].d);
                pipe_phys[p][31:12] = dent[2+p].ppn;
                pipe_pcd[p] = dent[2+p].cd;
                pipe_pwt[p] = dent[2+p].wt;
            end
            if (flush_all || flush_page) pipe_ok[p] = 0;
        end
    // Like QEMU, the TLB only caches permitted accesses: a miss, a write
    // through an entry with D clear, or a rights failure walks again, and
    // the walk decides whether to fault.
    logic need0, need1;
    // The read of a locked read-modify-write sets D in a page it may write, so
    // that no walk separates it from the write. A page it may not write faults
    // at the write, as in the reference.
    logic lw0, lw1;
    assign lw0 = req_write || (req_lock && hit0 && hwr0);
    assign lw1 = req_write || (req_lock && hit1 && hwr1);
    assign need0 = !hit0 || !hok0 || (lw0 && !dent[0].d);
    assign need1 = !hit1 || !hok1 || (lw1 && !dent[1].d);

    assign code_ok = rst_n && code_req && (!pg || cok);
    assign code_ppn = pg ? cent.ppn : code_vpn;
    assign code_fault = state == FAULT && walk_code;
    assign code_fault_code = fault_code;

    // Bus outputs
    logic [31:0] baddr;
    logic [63:0] bdata;
    logic bvalid, bwrite, bword, bdword, bqword, bwalk, bsplit, bpcd, bpwt;
    assign mem_valid = bvalid;
    assign mem_write = bwrite;
    assign mem_word = bword;
    assign mem_dword = bdword;
    assign mem_qword = bqword;
    assign mem_addr = baddr;
    assign mem_out = bdata;
    assign mem_walk = bwalk;
    logic lwalk;                     // the locked read and write of an A/D update
    assign mem_lock = bvalid && (bwalk ? lwalk : req_lock || req_desc);
    assign lock_open = lwalk || (req_desc && (state == DESC_RD || state == XFER));
    assign mem_split = bsplit;
    assign mem_clean = state == CLEAN0 || state == CLEAN1;
    assign mem_pcd = bpcd;
    assign mem_pwt = bpwt;
    assign mem_split_index = bi[2:0];
    assign mem_split_bytes = bytes;

    // A plain transfer completes in the cycle the bus is ready.
    logic [63:0] rdata_r;
    assign done = state == DONE || (state == FAULT && !walk_code) || (state == XFER && mem_ready);
    assign rdata = state == XFER ? mem_in : rdata_r;
    assign fault = state == FAULT;

    // Physical address of byte i of the request.
    function automatic logic [31:0] phys(input logic [31:0] lin, input logic [19:0] p);
        phys = pg ? {p, lin[11:0]} : lin;
    endfunction

    task automatic start_walk(input logic [19:0] vpn, input logic write, input logic user, input logic code);
        wvpn <= vpn;
        wwrite <= write;
        wuser <= user;
        walk_code <= code;
        miss_data <= !code;
        miss_code <= code;
        bvalid <= 1; bwrite <= 0; bword <= 1; bdword <= 1; bqword <= 0; bwalk <= 1; bsplit <= 0;
        lwalk <= 0;
        baddr <= {cr3[31:12], vpn[19:10], 2'b00};
        bpcd <= cr3[4]; bpwt <= cr3[3];
        state <= PDE;
    endtask

    task automatic fill(input logic [19:0] p, input logic u, input logic w,
                        input logic d, input logic big_page, input logic cdb, input logic wtb);
        fill_v <= !stale && !flush_all && !flush_page;
        fill_code <= walk_code;
        fill_big <= big_page;
        fill_vpn <= wvpn;
        fill_e <= '{ppn: p, cd: cdb, wt: wtb, u: u, w: w, d: d};
        bvalid <= 0;
        state <= FILL;
    endtask

    task automatic walk_fault(input logic present);
        fault_code <= {wuser, wwrite, present};
        // CR2: the original address on the first page, the page start on the second.
        fault_lin <= walk_code ? {wvpn, 12'b0} : (phase == 0 ? req_lin : {wvpn, 12'b0});
        bvalid <= 0;
        state <= FAULT;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            fill_v <= 0; fill_code <= 0; fill_big <= 0; fill_vpn <= 0; fill_e <= '0; stale <= 0;
            bvalid <= 0; bwrite <= 0; bword <= 0; bdword <= 0; bqword <= 0; bwalk <= 0; bsplit <= 0;
            baddr <= 0; bdata <= 0;
            phase <= 0;
            bpcd <= 0; bpwt <= 0;
            bi <= 0;
            walk_code <= 0; lwalk <= 0;
            miss_data <= 0; miss_code <= 0;
            fault_code <= 0;
            fault_lin <= 0;
            rdata_r <= 0;
        end else begin
            miss_data <= 0;
            miss_code <= 0;
            fill_v <= 0;
            // A flush during a walk: its result may be old, so walk again.
            if (state == IDLE) stale <= 0;
            else if (flush_all || flush_page) stale <= 1;
            case (state)
            IDLE: begin
                phase <= 0;
                if (req) begin
                    if (!pg) begin
                        // Untranslated: one transfer at the linear address.
                        if (req_probe) state <= DONE;
                        else begin
                            bvalid <= 1; bwrite <= req_write && !req_desc; bword <= req_size != 0; bdword <= req_size[1];
                            bqword <= req_size == 3;
                            bwalk <= 0; bsplit <= 0; baddr <= req_lin; bdata <= req_data;
                            bpcd <= 0; bpwt <= 0;
                            state <= req_desc ? DESC_RD : XFER;
                        end
                    end else if (need0) begin
                        phase <= 0;
                        start_walk(req_lin[31:12], lw0, req_user, 1'b0);
                    end else if (crossing && need1) begin
                        phase <= 1;
                        start_walk(lin_last[31:12], lw1, req_user, 1'b0);
                    end else if (req_probe) state <= DONE;
                    else if (!crossing) begin
                        bvalid <= 1; bwrite <= req_write && !req_desc; bword <= req_size != 0; bdword <= req_size[1];
                        bqword <= req_size == 3;
                        bwalk <= 0; bsplit <= 0; baddr <= phys(req_lin, dent[0].ppn); bdata <= req_data;
                        bpcd <= dent[0].cd; bpwt <= dent[0].wt;
                        state <= req_desc ? DESC_RD : XFER;
                    end else begin
                        ppn0 <= dent[0].ppn;
                        ppn1 <= dent[1].ppn;
                        cd0 <= dent[0].cd; wt0 <= dent[0].wt; cd1 <= dent[1].cd; wt1 <= dent[1].wt;
                        bpcd <= dent[0].cd; bpwt <= dent[0].wt;
                        bi <= 0;
                        acc <= 0;
                        bvalid <= 1; bwrite <= req_write; bword <= 0; bdword <= 0; bqword <= 0; bwalk <= 0; bsplit <= 1;
                        baddr <= phys(req_lin, dent[0].ppn); bdata <= {56'b0, req_data[7:0]};
                        state <= req_lock && !req_write ? CLEAN0 : SPLIT;
                    end
                end else if (code_req && code_allow && pg && !cok) begin
                    start_walk(code_vpn, 1'b0, code_user, 1'b1);
                end
            end
            PDE, PDE_RL: if (mem_ready) begin
                lwalk <= 0;
                pde <= mem_in[31:0];
                if (!mem_in[0]) walk_fault(1'b0);
                else if (pse && mem_in[7]) begin
                    // 4 MiB page: rights from the PDE alone.
                    if (!rights_ok(mem_in[2], mem_in[1], wuser, wwrite)) walk_fault(1'b1);
                    else if (!mem_in[5] || (wwrite && !mem_in[6])) begin
                        // Read again with LOCK#, then write (Intel 241428-003 sec. 6.3.3.2).
                        lwalk <= 1; bvalid <= 1; bwrite <= state == PDE_RL; bdata <= {32'b0, mem_in[31:0] | 32'h20 | (wwrite ? 32'h40 : 32'h0)};
                        state <= state == PDE_RL ? PDE_WR : PDE_RL;
                    end else begin
                        fill({mem_in[31:22], wvpn[9:0]}, mem_in[2], mem_in[1], mem_in[6], 1'b1, mem_in[4], mem_in[3]);
                    end
                end else if (!mem_in[5]) begin
                    lwalk <= 1; bvalid <= 1; bwrite <= state == PDE_RL; bdata <= {32'b0, mem_in[31:0] | 32'h20};
                    state <= state == PDE_RL ? PDE_WR : PDE_RL;
                end else begin
                    bvalid <= 1; bwrite <= 0;
                    baddr <= {mem_in[31:12], wvpn[9:0], 2'b00};
                    bpcd <= mem_in[4]; bpwt <= mem_in[3];
                    state <= PTE;
                end
            end
            PDE_WR: if (mem_ready) begin
                lwalk <= 0;
                if (pse && pde[7]) begin
                    fill({pde[31:22], wvpn[9:0]}, pde[2], pde[1], pde[6] || wwrite, 1'b1, pde[4], pde[3]);
                end else begin
                    pde <= pde | 32'h20;
                    bvalid <= 1; bwrite <= 0;
                    baddr <= {pde[31:12], wvpn[9:0], 2'b00};
                    bpcd <= pde[4]; bpwt <= pde[3];
                    state <= PTE;
                end
            end
            PTE, PTE_RL: if (mem_ready) begin
                lwalk <= 0;
                pte <= mem_in[31:0];
                if (!mem_in[0]) walk_fault(1'b0);
                else if (!rights_ok(pde[2] & mem_in[2], pde[1] & mem_in[1], wuser, wwrite)) walk_fault(1'b1);
                else if (!mem_in[5] || (wwrite && !mem_in[6])) begin
                    lwalk <= 1; bvalid <= 1; bwrite <= state == PTE_RL; bdata <= {32'b0, mem_in[31:0] | 32'h20 | (wwrite ? 32'h40 : 32'h0)};
                    state <= state == PTE_RL ? PTE_WR : PTE_RL;
                end else begin
                    fill(mem_in[31:12], pde[2] & mem_in[2], pde[1] & mem_in[1], mem_in[6], 1'b0, mem_in[4], mem_in[3]);
                end
            end
            PTE_WR: if (mem_ready) begin
                lwalk <= 0;
                fill(pte[31:12], pde[2] & pte[2], pde[1] & pte[1], pte[6] || wwrite, 1'b0, pte[4], pte[3]);
            end
            DESC_RD: if (mem_ready) begin
                // Only A (code and data) or B (TSS) changes; the other bits are the ones just read.
                // ASSUMPTION: P and the type are not checked again. If S changed, write back what was read.
                bwrite <= 1;
                bdata <= {56'b0, mem_in[4] != req_data[4] ? mem_in[7:0] :
                                   mem_in[4] ? mem_in[7:0] | 8'h01 : {mem_in[7:2], req_data[1], mem_in[0]}};
                state <= XFER;
            end
            XFER: if (mem_ready) begin
                bvalid <= 0;
                state <= IDLE;
            end
            // A locked operand on two pages: both lines leave the cache before the first locked cycle.
            CLEAN0: if (mem_ready) begin
                baddr <= {ppn1, 12'b0};
                state <= CLEAN1;
            end
            CLEAN1: if (mem_ready) begin
                baddr <= phys(req_lin, ppn0);
                state <= SPLIT;
            end
            SPLIT: if (mem_ready) begin
                logic [31:0] a;
                logic [3:0] n;
                acc[bi*8 +: 8] <= mem_in[7:0];
                n = bi + 4'd1;
                if (n == bytes) begin
                    bvalid <= 0;
                    rdata_r <= acc | ({56'b0, mem_in[7:0]} << (bi * 8));
                    state <= DONE;
                end else begin
                    a = req_lin + {28'b0, n};
                    bi <= n;
                    baddr <= phys(a, a[31:12] == req_lin[31:12] ? ppn0 : ppn1);
                    bdata <= {56'b0, req_data[n*8 +: 8]};
                    bpcd <= a[31:12] == req_lin[31:12] ? cd0 : cd1;
                    bpwt <= a[31:12] == req_lin[31:12] ? wt0 : wt1;
                end
            end
            FILL, DONE: state <= IDLE;
            FAULT: state <= IDLE;
            default: state <= IDLE;
            endcase
        end
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
