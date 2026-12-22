// Prefetch stage and code cache. Intel 241428-003 ch. 2 and 3: an 8 KiB
// two-way code cache with 32-byte lines, physically tagged and indexed by
// address bits 11:5 (which paging leaves unchanged), feeding 64 bytes of
// prefetch queue one line per clock. Lines are valid or invalid; stores by
// this processor and external snoops invalidate them.
//
// Bytes whose line is not cacheable (KEN# high, CR0.CD, PCD) enter the
// queue from the bus quadword. ASSUMPTION: a redirect abandons a pending
// miss; the bus read completes and may still install its line.
module p5_prefetch (
    input  logic clk, rst_n,
    // steering: redirect flushes for the execution stage, take follows a
    // predicted branch leaving D1
    input  logic redirect,
    input  logic [31:0] target,
    input  logic take,
    input  logic [31:0] take_target,
    input  logic [4:0] consume,
    output logic [21:0][7:0] win,
    output logic [6:0] count,
    output logic [31:0] qpc,             // linear address of win[0]
    output logic [31:0] fetch_pc,        // linear address after the queue
    output logic fetch_fault,            // the byte at fetch_pc has no translation
    // translation (p5_mmu code port)
    output logic xlate_req,
    output logic [19:0] xlate_vpn,
    input  logic xlate_ok, xlate_fault, xlate_pcd, xlate_pwt,
    input  logic [19:0] xlate_ppn,
    input  logic flush,                  // translations changed
    // code cache control
    input  logic cache_off,              // CR0.CD: no new lines
    input  logic inv_all,
    input  logic [3:0] inv,              // invalidate the line of inv_addr
    input  logic [3:0][31:5] inv_addr,
    output logic snoop_hit,              // inv_addr[3] is present (external snoop)
    output logic line_read,              // a cache line entered the queue
    // bus
    output logic c_req,
    output logic [31:3] c_addr,
    output logic c_cacheable, c_pcd, c_pwt,
    input  logic c_done, c_line_valid,
    input  logic [255:0] c_line
);
    logic [127:0] valid0, valid1, lru;
    logic [19:0] tags0 [128], tags1 [128];
    logic [255:0] lines0 [128], lines1 [128];
    logic [63:0][7:0] q;
    logic [6:0] cnt, left;
    logic [31:0] fa, la;
    logic steer, faulted;

    assign steer = redirect || take;
    assign la = redirect ? target : take ? take_target : fa;
    assign left = steer ? 7'd0 : cnt - {2'b0, consume};
    assign win = q[21:0];
    assign count = cnt;
    assign qpc = fa - {25'b0, cnt};
    assign fetch_pc = fa;
    assign fetch_fault = faulted;

    // One-entry translation of the current code page.
    logic tvalid, tpcd, tpwt, have, known, pcd, pwt;
    logic [19:0] tvpn, tppn, ppn;
    assign have = tvalid && tvpn == la[31:12] && !flush && !redirect;
    assign known = have || (xlate_ok && !flush);
    assign ppn = have ? tppn : xlate_ppn;
    assign pcd = have ? tpcd : xlate_pcd;
    assign pwt = have ? tpwt : xlate_pwt;
    assign xlate_req = rst_n && !have && !flush && (!faulted || steer);
    assign xlate_vpn = la[31:12];

    // Lookup. A line being written in this clock does not hit.
    logic [6:0] idx;
    logic hit0, hit1, busy_line, room, hit;
    logic [255:0] line;
    assign idx = la[11:5];
    assign hit0 = valid0[idx] && tags0[idx] == ppn;
    assign hit1 = valid1[idx] && tags1[idx] == ppn;
    always_comb begin
        busy_line = inv_all;
        for (int i = 0; i < 4; i++) if (inv[i] && inv_addr[i] == {ppn, idx}) busy_line = 1;
    end
    assign room = left <= 7'd32;
    assign hit = rst_n && room && known && (hit0 || hit1) && !busy_line && (!faulted || steer);
    assign line_read = hit;
    assign line = hit0 ? lines0[idx] : lines1[idx];

    // Miss handling
    logic busy, keep, kill;
    logic [31:3] mlin, mphys;
    logic mcache, mpcd, mpwt, victim;
    logic uncached_data;
    logic [6:0] midx;
    logic kill_now;
    assign midx = mphys[11:5];
    // ASSUMPTION: prefer invalid ways, breaking ties in favor of way zero.
    assign victim = valid0[midx] && (!valid1[midx] || lru[midx]);
    assign c_req = busy;
    assign c_addr = mphys;
    assign c_cacheable = mcache;
    assign c_pcd = mpcd;
    assign c_pwt = mpwt;
    always_comb begin
        kill_now = kill || inv_all;
        for (int i = 0; i < 4; i++) if (inv[i] && inv_addr[i] == mphys[31:5]) kill_now = 1;
    end
    assign uncached_data = busy && c_done && !c_line_valid && keep && !steer && !kill_now && fa[31:3] == mlin;
    assign snoop_hit = (busy && inv_addr[3] == mphys[31:5]) ||        // being filled
                       (valid0[inv_addr[3][11:5]] && tags0[inv_addr[3][11:5]] == inv_addr[3][31:12]) ||
                       (valid1[inv_addr[3][11:5]] && tags1[inv_addr[3][11:5]] == inv_addr[3][31:12]);

    logic [255:0] fresh;
    logic [5:0] fresh_n;
    always_comb begin
        if (hit) begin
            fresh = line >> {la[4:0], 3'b000};
            fresh_n = 6'd32 - {1'b0, la[4:0]};
        end else if (uncached_data) begin
            fresh = {192'b0, 64'(c_line >> {fa[4:3], 6'b0}) >> {fa[2:0], 3'b000}};
            fresh_n = 6'd8 - {3'b0, fa[2:0]};
        end else begin
            fresh = 0;
            fresh_n = 0;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt <= 0;
            fa <= 32'hfffffff0;
            faulted <= 0;
            tvalid <= 0; tvpn <= 0; tppn <= 0; tpcd <= 0; tpwt <= 0;
            valid0 <= '0; valid1 <= '0; lru <= '0;
            busy <= 0; keep <= 0; kill <= 0;
            mlin <= 0; mphys <= 0; mcache <= 0; mpcd <= 0; mpwt <= 0;
            q <= '0;
        end else begin
            if (flush || redirect) tvalid <= 0;
            if (steer) faulted <= 0;
            else if (xlate_fault) faulted <= 1;
            if (!have && known) begin
                tvalid <= 1;
                tvpn <= la[31:12]; tppn <= xlate_ppn;
                tpcd <= xlate_pcd; tpwt <= xlate_pwt;
            end
            // queue
            if (consume != 0 || steer || fresh_n != 0)
                q <= (steer ? 512'd0 : q >> {consume, 3'b000}) | ({256'b0, fresh} << {left[5:0], 3'b000});
            cnt <= left + {1'b0, fresh_n};
            fa <= la + {26'b0, fresh_n};
            if (hit) lru[idx] <= hit0;
            // misses
            if (steer) keep <= 0;
            if (busy) begin
                kill <= kill_now;
                if (c_done) begin
                    busy <= 0;
                    if (c_line_valid && !kill_now) begin
                        lru[midx] <= !victim;
                        if (victim) begin
                            lines1[midx] <= c_line; tags1[midx] <= mphys[31:12]; valid1[midx] <= 1;
                        end else begin
                            lines0[midx] <= c_line; tags0[midx] <= mphys[31:12]; valid0[midx] <= 1;
                        end
                    end
                end
            end else if (room && known && !hit0 && !hit1 && !busy_line && (!faulted || steer)) begin
                busy <= 1;
                keep <= 1;
                kill <= 0;
                mlin <= la[31:3];
                mphys <= {ppn, la[11:3]};
                mcache <= !cache_off && !pcd;
                mpcd <= pcd;
                mpwt <= pwt;
            end
            for (int i = 0; i < 4; i++) if (inv[i]) begin
                if (tags0[inv_addr[i][11:5]] == inv_addr[i][31:12]) valid0[inv_addr[i][11:5]] <= 0;
                if (tags1[inv_addr[i][11:5]] == inv_addr[i][31:12]) valid1[inv_addr[i][11:5]] <= 0;
            end
            if (inv_all) begin valid0 <= '0; valid1 <= '0; end
        end
    end
endmodule
