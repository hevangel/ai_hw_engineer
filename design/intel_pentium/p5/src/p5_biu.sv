// Bus unit: one 64-bit P5 bus shared by the data cache, code cache, I/O,
// interrupt acknowledge and special cycles. Intel 241428-003 ch. 5 (pins),
// 6 (bus cycles; tables 6-5 cycle definition, 6-10 cacheability, 6-12 burst
// order) and 18.
//
//  * Non-pipelined: NA# is not used, so one cycle is outstanding.
//  * A line fill needs CACHE# low and KEN# low with the first BRDY#; it then
//    takes four transfers in the order addr[4:3] XOR beat. Write-back bursts
//    run from quadword 0 to 3. WB/WT# is sampled with the first transfer.
//  * BOFF# aborts the cycle, which restarts from its first transfer.
//  * HOLD is granted (HLDA) between cycles, before a waiting request, except
//    inside a locked sequence. BOFF# does not affect HLDA (ch. 5, HLDA).
//  * The write-back of a snooped line goes before everything else, also with
//    AHOLD high, inside a locked sequence (with LOCK# low) and before a cycle
//    that BOFF# aborted (sec. 6.3.3.4 and 6.4).
//  * EADS# snoops both caches while AHOLD, HLDA or BOFF# keeps this unit off
//    the address bus. HIT# and HITM# are valid two clocks later; HITM#
//    stays low until the modified line is written back.
// ASSUMPTION: a snoop write-back is not started while HOLD is granted or
// BOFF# is low, and A31-A3 are driven for it even with AHOLD high.
module p5_biu (
    input  logic clk, rst_n,
    // data cache client
    input  logic d_req, d_write, d_line, d_cacheable, d_lock, d_pcd, d_pwt,
    input  logic [31:3] d_addr,
    input  logic [7:0] d_be,
    input  logic [63:0] d_wdata,
    input  logic [255:0] d_wline,
    output logic d_done, d_filled, d_wb,
    output logic d_active,               // its cycle is on the bus and is not aborted
    input  logic lock_hold,              // the locked sequence is still open
    // code cache client
    input  logic c_req, c_cacheable, c_pcd, c_pwt, c_wait,
    input  logic [31:3] c_addr,
    output logic c_done, c_filled,
    output logic [255:0] r_line,
    output logic [63:0] r_quad,
    // I/O
    input  logic io_req, io_write,
    input  logic [15:0] io_port,
    input  logic [2:0] io_bytes,
    input  logic [31:0] io_wdata,
    output logic io_done,
    output logic [31:0] io_rdata,
    // interrupt acknowledge: two locked cycles; the vector comes in the second
    input  logic inta_req,
    output logic inta_done,
    output logic [7:0] inta_vector,
    // special cycle: byte enables select the kind (table 6-9)
    input  logic sp_req,
    input  logic [7:0] sp_be_n,
    input  logic [31:0] sp_addr,         // branch trace: target address
    input  logic sp_code32,
    output logic sp_done,
    // snoop client
    output logic snp_valid, snp_inv,
    output logic [31:5] snp_addr,
    input  logic snp_hit, snp_mod, snp_pending,
    input  logic s_req,                  // write-back of a snooped line
    input  logic [31:5] s_addr,
    input  logic [255:0] s_wline,
    output logic s_done,
    // pins
    output logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n, pcd, pwt,
    output logic [31:3] a,
    output logic [7:0] be_n,
    output logic [63:0] d_out,
    output logic d_oe,
    input  logic [63:0] d_in,
    input  logic brdy_n, ken_n, wb_wt_n, boff_n,
    input  logic ahold, hold, eads_n, inv,
    input  logic [31:5] a_in,
    output logic hlda, hit_n, hitm_n, breq,
    // parity: even over each data byte and over A31-A5; checked on reads
    // and inquiries (Intel 241428-003 ch. 12)
    output logic [7:0] dp_out,
    input  logic [7:0] dp_in,
    input  logic dp_valid,               // the system drives parity
    output logic pchk_n, ap_out, apchk_n,
    input  logic ap_in,
    input  logic pen_n, buschk_n,
    output logic [3:0] bt,               // BT3-BT0 of a branch trace message
    output logic busy,
    // machine check report
    output logic mc_set,
    output logic [31:0] mc_addr,
    output logic [3:0] mc_type
);
    typedef enum logic [2:0] {IDLE, T1, T2, HELD} state_t;
    state_t state;
    typedef enum logic [2:0] {N_D, N_C, N_IO, N_INTA, N_SP, N_S} who_t;
    who_t who;
    logic [1:0] beat, slot;
    logic burst, second, locked;
    logic [255:0] line;

    // I/O operands that cross a dword take two cycles, low port first.
    logic [15:0] iop;
    logic [2:0] ion, iogot;
    logic [7:0] iobe;
    always_comb begin
        iop = io_port + {13'b0, iogot};
        ion = io_bytes - iogot;
        if (ion > 3'd4 - {1'b0, iop[1:0]}) ion = 3'd4 - {1'b0, iop[1:0]};
        iobe = 8'(((9'd1 << ion) - 9'd1) << iop[2:0]);
    end

    logic go_s, go_d, go_c, go_io, go_inta, go_sp, grant, own;
    assign go_s = !hlda && boff_n && state == IDLE && s_req;
    // Before the first locked cycle HOLD can still be granted (sec. 6.3.3.3).
    assign grant = hold && !locked;
    assign own = !hlda && boff_n && state == IDLE && !grant && !ahold && !snp_pending && !snp_valid;
    assign go_d = own && d_req;
    assign go_inta = own && !go_d && inta_req;
    assign go_io = own && !go_d && !go_inta && io_req;
    assign go_sp = own && !go_d && !go_inta && !go_io && sp_req;
    assign go_c = own && !go_d && !go_inta && !go_io && !go_sp && c_req && !c_wait &&
                  !d_req && !lock_hold && !locked;
    assign breq = s_req || d_req || c_req || io_req || inta_req || sp_req;

    logic xfer;
    assign xfer = state == T2 && !brdy_n && boff_n;
    // Only the first BRDY# can convert a read to a line fill.
    logic is_line, filling;
    assign is_line = !cache_n && beat == 0 && !w_r_n ? !ken_n : burst;
    assign filling = is_line;
    logic fin;
    assign fin = xfer && (is_line ? beat == 3 : 1'b1);
    assign slot = w_r_n ? beat : a[4:3] ^ beat;

    assign d_active = (state == T1 || state == T2) && who == N_D && boff_n;
    assign d_done = fin && who == N_D;
    assign s_done = fin && who == N_S;
    assign c_done = fin && who == N_C;
    assign sp_done = fin && who == N_SP;
    assign inta_done = fin && who == N_INTA && second;
    assign inta_vector = d_in[7:0];
    assign io_done = fin && who == N_IO && iogot + ion == io_bytes;
    assign d_filled = filling;
    assign c_filled = filling;
    logic wb_first;
    assign d_wb = beat == 0 ? wb_wt_n : wb_first;
    always_comb begin
        r_line = line;
        r_line[{slot, 6'b0} +: 64] = d_in;
        r_quad = beat == 0 ? d_in : line[{a[4:3], 6'b0} +: 64];
    end
    logic [31:0] iod, iopart;
    assign iopart = 32'((d_in >> {iop[2:0], 3'b000}) & ((64'd1 << {ion, 3'b000}) - 64'd1)) << {iogot[1:0], 3'b000};
    assign io_rdata = iod | iopart;

    logic [63:0] iow;
    assign iow = 64'(io_wdata >> {iogot[1:0], 3'b000}) << {iop[2:0], 3'b000};
    assign ads_n = state != T1;
    assign lock_n = !locked;
    always_comb begin
        d_out = who == N_S ? s_wline[{beat, 6'b0} +: 64] : who == N_D && burst ? d_wline[{beat, 6'b0} +: 64] : who == N_IO ? iow : d_wdata;
        d_oe = state == T2 && w_r_n;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; who <= N_D;
            a <= 0; be_n <= 8'hff; m_io_n <= 1; d_c_n <= 0; w_r_n <= 0; cache_n <= 1; pcd <= 0; pwt <= 0;
            burst <= 0; beat <= 0; second <= 0; locked <= 0; hlda <= 0;
            line <= 0; wb_first <= 0; iogot <= 0; iod <= 0;
        end else begin
            if (io_done || !io_req) begin iogot <= 0; iod <= 0; end
            if (!inta_req) second <= 0;
            if (locked && !lock_hold && !inta_req && state == IDLE && !(d_req && d_lock)) locked <= 0;
            case (state)
                IDLE: begin
                    beat <= 0;
                    burst <= 0;
                    if (go_s) begin
                        who <= N_S; state <= T1;
                        a <= {s_addr, 2'b00}; be_n <= 8'h00;
                        m_io_n <= 1; d_c_n <= 1; w_r_n <= 1; cache_n <= 0; pcd <= 0; pwt <= 0;
                        burst <= 1;
                    end else if (grant) begin
                        hlda <= 1;
                        state <= HELD;
                    end else if (go_d) begin
                        who <= N_D; state <= T1;
                        a <= d_addr; be_n <= d_line && d_write ? 8'h00 : ~d_be;
                        m_io_n <= 1; d_c_n <= 1; w_r_n <= d_write; cache_n <= !d_cacheable;
                        burst <= d_line && d_write;
                        pcd <= d_pcd; pwt <= d_pwt;
                        // Write-backs come before the first locked cycle (p5_mmu.sv CLEAN0,
                        // p5_dcache.sv lock_hold); only a snoop can add one (go_s).
                        locked <= d_lock;
                    end else if (go_inta) begin
                        // First cycle A31-A3 = 0 and BE4# low, second BE0# low.
                        who <= N_INTA; state <= T1;
                        a <= 0; be_n <= second ? 8'hfe : 8'hef;
                        m_io_n <= 0; d_c_n <= 0; w_r_n <= 0; cache_n <= 1; pcd <= 0; pwt <= 0;
                        locked <= 1;
                    end else if (go_io) begin
                        who <= N_IO; state <= T1;
                        a <= {16'b0, iop[15:3]}; be_n <= ~iobe;
                        m_io_n <= 0; d_c_n <= 1; w_r_n <= io_write; cache_n <= 1; pcd <= 0; pwt <= 0;
                    end else if (go_sp) begin
                        who <= N_SP; state <= T1;
                        a <= sp_be_n == 8'hdf ? sp_addr[31:3] : 29'd0; be_n <= sp_be_n;
                        m_io_n <= 0; d_c_n <= 0; w_r_n <= 1; cache_n <= 1; pcd <= 0; pwt <= 0;
                    end else if (go_c) begin
                        who <= N_C; state <= T1;
                        a <= c_addr; be_n <= 8'h00;
                        m_io_n <= 1; d_c_n <= 0; w_r_n <= 0; cache_n <= !c_cacheable; pcd <= c_pcd; pwt <= c_pwt;
                    end
                end
                T1: state <= boff_n ? T2 : IDLE;
                T2: if (!boff_n) state <= IDLE;
                else if (!brdy_n) begin
                    line[{slot, 6'b0} +: 64] <= d_in;
                    if (beat == 0) wb_first <= wb_wt_n;
                    burst <= is_line;
                    if (!fin) beat <= beat + 2'd1;
                    else begin
                        state <= IDLE;
                        if (who == N_IO) begin iogot <= iogot + ion; iod <= iod | iopart; if (io_done) begin iogot <= 0; iod <= 0; end end
                        if (who == N_INTA) second <= !second;
                    end
                end
                HELD: if (!hold) begin
                    hlda <= 0;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end

    // Parity and bus errors
    logic perr;
    always_comb begin
        for (int i = 0; i < 8; i++) dp_out[i] = ^d_out[8*i +: 8];
        perr = 0;
        for (int i = 0; i < 8; i++) if ((!be_n[i] || is_line) && (^d_in[8*i +: 8]) != dp_in[i]) perr = 1;
        perr = perr && xfer && !w_r_n && dp_valid;
    end
    assign busy = state == T1 || state == T2;
    assign ap_out = ^a[31:5];
    assign bt = {sp_code32, sp_addr[2:0]};
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pchk_n <= 1; apchk_n <= 1; mc_set <= 0; mc_addr <= 0; mc_type <= 0;
        end else begin
            pchk_n <= !perr;
            apchk_n <= !(dp_valid && !eads_n && (ahold || hlda || !boff_n) && (^a_in) != ap_in);
            mc_set <= xfer && (!buschk_n || (perr && !pen_n));
            if (xfer) begin
                mc_addr <= {a, 3'b000};
                mc_type <= {locked, m_io_n, d_c_n, w_r_n};
            end
        end
    end

    // Snoops. EADS# is sampled whenever the address bus is an input.
    logic r_hit, r_mod, r_valid;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            snp_valid <= 0; snp_inv <= 0; snp_addr <= 0;
            hit_n <= 1; hitm_n <= 1;
        end else begin
            snp_valid <= !eads_n && (ahold || hlda || !boff_n) && hitm_n && !snp_valid;
            snp_inv <= inv;
            snp_addr <= a_in;
            if (r_valid) begin
                hit_n <= !r_hit;
                hitm_n <= !r_mod;
            end else if (!snp_pending) hitm_n <= 1;
        end
    end
    assign r_valid = snp_valid;
    assign r_hit = snp_hit;
    assign r_mod = snp_mod;
endmodule
