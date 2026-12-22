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
// Transfer size flags are cumulative: mem_word for 2 or more bytes,
// mem_dword for 4 or more, mem_qword for 8 (x87 operands).
// Page-walk cycles drive mem_walk; the replay bench serves them from its
// memory image and does not compare them (tb/README_paging_reference.md).
// Page offsets of CR3, the flush address and the entries are not used.
/* verilator lint_off UNUSEDSIGNAL */
module p5_mmu #(parameter int TLB = 32) (
    input  logic clk, rst_n,
    input  logic pg, wp, pse,
    input  logic [31:0] cr3,
    input  logic flush_all, flush_page,
    input  logic [31:0] flush_addr,
    // data access
    input  logic req, req_write, req_user, req_probe, req_lock,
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
    output logic [1:0] pipe_ok, pipe_pcd, pipe_pwt,
    output logic [1:0][31:0] pipe_phys,
    output logic miss_data, miss_code,     // a walk starts (performance events)
    // data bus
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
    // Packed arrays: Verilator commits them as whole vectors.
    logic [TLB-1:0] tv, tu, tw, td, tl, tcd, twt;
    logic [TLB-1:0][19:0] tvpn, tppn;
    logic [$clog2(TLB)-1:0] victim;

    function automatic logic rights_ok(input logic u, input logic w, input logic user, input logic write);
        rights_ok = !(user && !u) && !(write && !w && (user || wp));
    endfunction

    // ---------------- sequencer ----------------
    typedef enum logic [3:0] {IDLE, PDE, PDE_WR, PTE, PTE_WR, XFER, SPLIT, DONE, FAULT} state_t;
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

    // Combinational TLB lookups for the data request (both pages) and code.
    logic hit0, hit1, chit;
    logic [19:0] hppn0, hppn1, cppn;
    logic hok0, hok1, cok, hd0, hd1, hcd0, hwt0, hcd1, hwt1, hwr0, hwr1;
    always_comb begin
        hit0 = 0; hit1 = 0; chit = 0;
        hppn0 = 0; hppn1 = 0; cppn = 0;
        hok0 = 0; hok1 = 0; cok = 0; hd0 = 0; hd1 = 0;
        hwr0 = 0; hwr1 = 0;
        hcd0 = 0; hwt0 = 0; hcd1 = 0; hwt1 = 0; code_pcd = 0; code_pwt = 0;
        if (pg) for (int i = 0; i < TLB; i++) begin
            if (tv[i] && tvpn[i] == req_lin[31:12]) begin
                hit0 = 1; hppn0 = tppn[i]; hok0 = rights_ok(tu[i], tw[i], req_user, req_write); hd0 = td[i];
                hwr0 = rights_ok(tu[i], tw[i], req_user, 1'b1);
                hcd0 = tcd[i]; hwt0 = twt[i];
            end
            if (tv[i] && tvpn[i] == lin_last[31:12]) begin
                hit1 = 1; hppn1 = tppn[i]; hok1 = rights_ok(tu[i], tw[i], req_user, req_write); hd1 = td[i];
                hwr1 = rights_ok(tu[i], tw[i], req_user, 1'b1);
                hcd1 = tcd[i]; hwt1 = twt[i];
            end
            if (tv[i] && tvpn[i] == code_vpn) begin
                chit = 1; cppn = tppn[i]; cok = rights_ok(tu[i], 1'b1, code_user, 1'b0);
                code_pcd = tcd[i]; code_pwt = twt[i];
            end
        end
    end
    always_comb begin
        for (int p = 0; p < 2; p++) begin
            pipe_ok[p] = !pg;
            pipe_phys[p] = pipe_lin[p];
            pipe_pcd[p] = 0;
            pipe_pwt[p] = 0;
            if (pg) for (int i = 0; i < TLB; i++)
                if (tv[i] && tvpn[i] == pipe_lin[p][31:12]) begin
                    pipe_ok[p] = rights_ok(tu[i], tw[i], pipe_user, pipe_write[p]) && (!pipe_write[p] || td[i]);
                    pipe_phys[p][31:12] = tppn[i];
                    pipe_pcd[p] = tcd[i];
                    pipe_pwt[p] = twt[i];
                end
            if (flush_all || flush_page) pipe_ok[p] = 0;
        end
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
    assign need0 = !hit0 || !hok0 || (lw0 && !hd0);
    assign need1 = !hit1 || !hok1 || (lw1 && !hd1);

    assign code_ok = rst_n && code_req && (!pg || (chit && cok));
    assign code_ppn = pg ? cppn : code_vpn;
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
    assign mem_lock = bvalid && req_lock && !bwalk;
    assign mem_split = bsplit;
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
        baddr <= {cr3[31:12], vpn[19:10], 2'b00};
        bpcd <= cr3[4]; bpwt <= cr3[3];
        state <= PDE;
    endtask

    task automatic fill(input logic [19:0] vpn, input logic [19:0] p, input logic u, input logic w,
                        input logic d, input logic big_page, input logic cdb, input logic wtb);
        logic found;
        found = 0;
        for (int i = 0; i < TLB; i++)
            if (tv[i] && tvpn[i] == vpn) begin
                found = 1;
                tppn[i] <= p; tu[i] <= u; tw[i] <= w; td[i] <= d; tl[i] <= big_page;
                tcd[i] <= cdb; twt[i] <= wtb;
            end
        if (!found) begin
            tv[victim] <= 1; tvpn[victim] <= vpn; tppn[victim] <= p;
            tu[victim] <= u; tw[victim] <= w; td[victim] <= d; tl[victim] <= big_page;
            tcd[victim] <= cdb; twt[victim] <= wtb;
            victim <= victim + 1'b1;
        end
    endtask

    task automatic walk_fault(input logic present);
        fault_code <= {wuser, wwrite, present};
        // CR2: the original address on the first page, the page start on the second.
        fault_lin <= walk_code ? {wvpn, 12'b0} : (phase == 0 ? req_lin : {wvpn, 12'b0});
        bvalid <= 0;
        state <= FAULT;
    endtask

    // Continue after a translation of page `phase` is available.
    task automatic next_step;
        bvalid <= 0;
        state <= IDLE;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            tv <= '0;
            victim <= 0;
            bvalid <= 0; bwrite <= 0; bword <= 0; bdword <= 0; bqword <= 0; bwalk <= 0; bsplit <= 0;
            baddr <= 0; bdata <= 0;
            phase <= 0;
            bpcd <= 0; bpwt <= 0;
            bi <= 0;
            walk_code <= 0;
            miss_data <= 0; miss_code <= 0;
            fault_code <= 0;
            fault_lin <= 0;
            rdata_r <= 0;
        end else begin
            miss_data <= 0;
            miss_code <= 0;
            if (flush_all) tv <= '0;
            else if (flush_page)
                for (int i = 0; i < TLB; i++)
                    if (tv[i] && (tvpn[i] == flush_addr[31:12] ||
                                  (tl[i] && tvpn[i][19:10] == flush_addr[31:22]))) tv[i] <= 0;
            case (state)
            IDLE: begin
                phase <= 0;
                if (req) begin
                    if (!pg) begin
                        // Untranslated: one transfer at the linear address.
                        if (req_probe) state <= DONE;
                        else begin
                            bvalid <= 1; bwrite <= req_write; bword <= req_size != 0; bdword <= req_size[1];
                            bqword <= req_size == 3;
                            bwalk <= 0; bsplit <= 0; baddr <= req_lin; bdata <= req_data;
                            bpcd <= 0; bpwt <= 0;
                            state <= XFER;
                        end
                    end else if (need0) begin
                        phase <= 0;
                        start_walk(req_lin[31:12], lw0, req_user, 1'b0);
                    end else if (crossing && need1) begin
                        phase <= 1;
                        start_walk(lin_last[31:12], lw1, req_user, 1'b0);
                    end else if (req_probe) state <= DONE;
                    else if (!crossing) begin
                        bvalid <= 1; bwrite <= req_write; bword <= req_size != 0; bdword <= req_size[1];
                        bqword <= req_size == 3;
                        bwalk <= 0; bsplit <= 0; baddr <= phys(req_lin, hppn0); bdata <= req_data;
                        bpcd <= hcd0; bpwt <= hwt0;
                        state <= XFER;
                    end else begin
                        ppn0 <= hppn0;
                        ppn1 <= hppn1;
                        cd0 <= hcd0; wt0 <= hwt0; cd1 <= hcd1; wt1 <= hwt1;
                        bpcd <= hcd0; bpwt <= hwt0;
                        bi <= 0;
                        acc <= 0;
                        bvalid <= 1; bwrite <= req_write; bword <= 0; bdword <= 0; bqword <= 0; bwalk <= 0; bsplit <= 1;
                        baddr <= phys(req_lin, hppn0); bdata <= {56'b0, req_data[7:0]};
                        state <= SPLIT;
                    end
                end else if (code_req && code_allow && pg && !(chit && cok)) begin
                    start_walk(code_vpn, 1'b0, code_user, 1'b1);
                end
            end
            PDE: if (mem_ready) begin
                pde <= mem_in[31:0];
                if (!mem_in[0]) walk_fault(1'b0);
                else if (pse && mem_in[7]) begin
                    // 4 MiB page: rights from the PDE alone.
                    if (!rights_ok(mem_in[2], mem_in[1], wuser, wwrite)) walk_fault(1'b1);
                    else if (!mem_in[5] || (wwrite && !mem_in[6])) begin
                        bvalid <= 1; bwrite <= 1; bdata <= {32'b0, mem_in[31:0] | 32'h20 | (wwrite ? 32'h40 : 32'h0)};
                        state <= PDE_WR;
                    end else begin
                        fill(wvpn, {mem_in[31:22], wvpn[9:0]}, mem_in[2], mem_in[1], mem_in[6], 1'b1, mem_in[4], mem_in[3]);
                        next_step();
                    end
                end else if (!mem_in[5]) begin
                    bvalid <= 1; bwrite <= 1; bdata <= {32'b0, mem_in[31:0] | 32'h20};
                    state <= PDE_WR;
                end else begin
                    bvalid <= 1; bwrite <= 0;
                    baddr <= {mem_in[31:12], wvpn[9:0], 2'b00};
                    bpcd <= mem_in[4]; bpwt <= mem_in[3];
                    state <= PTE;
                end
            end
            PDE_WR: if (mem_ready) begin
                if (pse && pde[7]) begin
                    fill(wvpn, {pde[31:22], wvpn[9:0]}, pde[2], pde[1], pde[6] || wwrite, 1'b1, pde[4], pde[3]);
                    next_step();
                end else begin
                    pde <= pde | 32'h20;
                    bvalid <= 1; bwrite <= 0;
                    baddr <= {pde[31:12], wvpn[9:0], 2'b00};
                    bpcd <= pde[4]; bpwt <= pde[3];
                    state <= PTE;
                end
            end
            PTE: if (mem_ready) begin
                pte <= mem_in[31:0];
                if (!mem_in[0]) walk_fault(1'b0);
                else if (!rights_ok(pde[2] & mem_in[2], pde[1] & mem_in[1], wuser, wwrite)) walk_fault(1'b1);
                else if (!mem_in[5] || (wwrite && !mem_in[6])) begin
                    bvalid <= 1; bwrite <= 1; bdata <= {32'b0, mem_in[31:0] | 32'h20 | (wwrite ? 32'h40 : 32'h0)};
                    state <= PTE_WR;
                end else begin
                    fill(wvpn, mem_in[31:12], pde[2] & mem_in[2], pde[1] & mem_in[1], mem_in[6], 1'b0, mem_in[4], mem_in[3]);
                    next_step();
                end
            end
            PTE_WR: if (mem_ready) begin
                fill(wvpn, pte[31:12], pde[2] & pte[2], pde[1] & pte[1], pte[6] || wwrite, 1'b0, pte[4], pte[3]);
                next_step();
            end
            XFER: if (mem_ready) begin
                bvalid <= 0;
                state <= IDLE;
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
            DONE: state <= IDLE;
            FAULT: state <= IDLE;
            default: state <= IDLE;
            endcase
        end
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
