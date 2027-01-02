// Split transactions below p6_l2. The agent port represents bus phases
// as handshakes in the core clock domain. The bus agent arbitrates by
// granting the address phase and can stretch individual data beats.
// Tags 0..4 are L2 miss IDs. A deferred request keeps its tag but
// releases its in-order queue credit until the agent returns the line.
module p6_bus #(parameter int IOQ = 4) (
    input  logic clk, rst_n,
    input  logic brq_v, brq_own,
    input  logic [2:0] brq_id,
    input  logic [35:3] brq_pa,
    output logic brq_ready, brs_v, brs_shared,
    output logic [2:0] brs_id,
    output logic [1:0] brs_chunk,
    output logic [63:0] brs_d,
    input  logic bwb_v,
    input  logic [35:5] bwb_pa,
    input  logic [255:0] bwb_d,
    output logic wb_idle, bwb_ready,
    output logic bsn_v, bsn_inv,
    output logic [35:5] bsn_pa,
    input  logic bsn_ready, bsr_v, bsr_hit, bsr_hitm,
    input  logic [255:0] bsr_d,
    // Address. Writes have tag 5 and complete with their last data beat.
    output logic req, own, write_line,
    output logic [2:0] id,
    output logic [35:3] pa,
    input  logic grant,
    // Read response. 0 = data, 1 = retry, 2 = deferred, 3 = hard
    // error before the first beat. Four data beats
    // in critical-word-first XOR order, with a shared indication on each.
    input  logic rsp, shared_line,
    input  logic [1:0] response,
    input  logic [2:0] rid,
    input  logic [63:0] data_in,
    output logic bus_error,
    output logic [35:3] bus_error_pa,
    output logic [5:0] bus_error_type,
    // Incoming snoop and hit status. HITM and writebacks share data out.
    input  logic snoop, invalidate,
    input  logic [35:5] snoop_pa,
    output logic snoop_ready, snoop_done, hit, hitm,
    output logic data_v, intervention,
    output logic [1:0] beat,
    output logic [63:0] data_out,
    input  logic data_ready
);
    typedef enum logic [2:0] {FREE, QUEUED, SENT, DEFERRED, RETURNING, REISSUE} phase_t;
    phase_t phase [5];
    logic [35:3] address [5];
    logic [4:0] exclusive;
    logic [1:0] count [5];
    logic [2:0] credits, pick, retry;
    logic wb, sending, probing;
    logic [35:5] victim;
    logic [255:0] line;
    logic [2:0] active;
    logic pending;
    // Independent rotations: issuing an address must not move a
    // deferred tag farther from the next free queue credit.
    logic [2:0] issue_first, credit_first;

    function automatic logic [2:0] choose(input phase_t wanted, input logic [2:0] first);
        logic [2:0] above, wrapped;
        above = 7; wrapped = 7;
        for (int i = 4; i >= 0; i--) if (phase[i] == wanted) begin
            if (3'(i) >= first) above = 3'(i);
            else wrapped = 3'(i);
        end
        return above == 7 ? wrapped : above;
    endfunction

    always_comb begin
        credits = 3'(wb);
        pick = choose(QUEUED, issue_first);
        retry = choose(REISSUE, credit_first);
        for (int i = 4; i >= 0; i--) begin
            if (phase[i] inside {QUEUED, SENT}) credits++;
        end
    end
    // Hold arbitration stable even if a lower ID arrives while stalled.
    assign req = pending;
    assign id = active;
    assign write_line = active == 5;
    assign pa = write_line ? {victim, 2'b00} : address[active];
    assign own = write_line || exclusive[active];
    assign wb_idle = !wb;
    assign bwb_ready = retry == 7 && !wb && !probing && !sending && !(snoop && bsn_ready) && credits < 3'(IOQ);
    assign brq_ready = retry == 7 && credits < 3'(IOQ) && !(bwb_v && bwb_ready) &&
                       phase[brq_id] == FREE && !(wb && victim == brq_pa[35:5]);
    assign brs_v = rsp && rid < 5 && response == 0 && phase[rid] inside {SENT, DEFERRED, RETURNING};
    // V3 table 16-7. The miss slot retains the original address and
    // ownership request even after the agent has deferred the line.
    assign bus_error = rsp && rid < 5 && response == 3 && count[rid] == 0 &&
                       phase[rid] inside {SENT, DEFERRED};
    assign bus_error_pa = address[rid];
    assign bus_error_type = rid == 4 ? 6'd2 : exclusive[rid] ? 6'd4 : 6'd0;
    assign brs_chunk = address[rid][4:3] ^ count[rid];
    assign brs_id = rid;
    assign brs_d = data_in;
    assign brs_shared = shared_line;

    assign snoop_ready = !wb && !probing && !sending && bsn_ready;
    assign bsn_v = snoop && !wb && !probing && !sending;
    assign bsn_inv = invalidate;
    assign bsn_pa = snoop_pa;
    assign snoop_done = bsr_v;
    assign hit = bsr_hit;
    assign hitm = bsr_hitm;
    assign data_v = sending;
    assign intervention = sending && !wb;
    assign data_out = line[64*beat +: 64];

    always_ff @(posedge clk) begin
        if (brq_v && brq_ready) begin
            phase[brq_id] <= QUEUED;
            address[brq_id] <= brq_pa;
            exclusive[brq_id] <= brq_own;
            count[brq_id] <= 0;
        end
        if (bwb_v && bwb_ready) begin
            wb <= 1; victim <= bwb_pa; line <= bwb_d;
        end
        if (!pending) begin
            if (wb && !sending) begin pending <= 1; active <= 5; end
            else if (pick != 7) begin
                pending <= 1; active <= pick;
                issue_first <= pick == 4 ? 0 : pick + 1;
            end
        end else if (grant) begin
            pending <= 0;
            if (write_line) begin sending <= 1; beat <= 0; end
            else phase[active] <= SENT;
        end
        // Discard the failed response. Retry the entire line so that a
        // fill cannot leave the core waiting on a dead tag. A deferred
        // line has already returned its credit and must reacquire one.
        if (retry != 7 && credits < 3'(IOQ)) begin
            phase[retry] <= QUEUED;
            credit_first <= retry == 4 ? 0 : retry + 1;
        end
        if (bus_error) phase[rid] <= phase[rid] == SENT ? QUEUED : REISSUE;
        if (rsp && rid < 5 && phase[rid] == SENT && count[rid] == 0) begin
            if (response == 1) phase[rid] <= QUEUED;
            if (response == 2) phase[rid] <= DEFERRED;
        end
        if (brs_v) begin
            count[rid] <= count[rid] + 1;
            if (count[rid] == 3) phase[rid] <= FREE;
            else if (phase[rid] == DEFERRED) phase[rid] <= RETURNING;
        end
        if (snoop && snoop_ready) probing <= 1;
        if (bsr_v) begin
            probing <= 0;
            if (bsr_hitm) begin line <= bsr_d; sending <= 1; beat <= 0; end
        end
        if (data_v && data_ready) begin
            beat <= beat + 1;
            if (beat == 3) begin sending <= 0; wb <= 0; end
        end
        if (!rst_n) begin
            issue_first <= 0; credit_first <= 0;
            pending <= 0; active <= 0; wb <= 0; sending <= 0; probing <= 0; beat <= 0;
            for (int i = 0; i < 5; i++) phase[i] <= FREE;
        end
    end
`ifdef FORMAL_BUS
    `include "p6_bus_seq.svh"
`endif
endmodule
