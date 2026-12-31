`timescale 1ns/1ps
// CPU to PCI posted write buffer (82434LX data sheet 3.2.15, 3.2.16): four
// dwords. With posting on (53h bit 1) a memory write ends at once; with bursts
// on (54h bit 1) writes to successive dwords go out in one transaction. Every
// other processor cycle waits until the buffer is empty, so PCI sees the
// processor's cycles in order. The data itself waits in the 82423TX's PCI
// post buffer, pushed from the processor bus with hd_push; this block keeps
// the addresses and byte enables in the same order.
// ASSUMPTION: A20 (spec): depth, which cycles post, and error handling.
module cdc_post (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        burst_en,
    // a PCI master's data is not yet visible: the processor's own cycle, which
    // may be a read of the device that wrote it, does not end until it is
    input  wire logic        hold,
    // HD does not have the processor's data (a line is being written back, or
    // the processor is backed off): none can be taken
    input  wire logic        hd_busy,
    // processor side, held until done
    input  wire logic        h_req,
    input  wire logic [3:0]  h_cmd,
    input  wire logic [31:0] h_ad,
    input  wire logic [3:0]  h_be,
    output logic             h_done,
    output logic             h_mabort,
    output logic             h_tabort,
    // PCI master
    output logic             m_req,
    output logic [3:0]       m_cmd,
    output logic [31:0]      m_ad,
    output logic [3:0]       m_be,
    output logic             m_more,
    input  wire logic        m_accept,
    input  wire logic        m_done,
    input  wire logic        m_mabort,
    input  wire logic        m_tabort,
    // errors of posted writes, which the processor no longer waits for
    output logic             ev_mabort,
    output logic             ev_tabort,
    // the data path takes the processor's data this clock
    output logic             hd_push
);
    localparam logic [3:0] CmdSpecial = 4'h1, CmdMemWrite = 4'h7;

    logic [3:0][29:0] addr_q;              // [0] is the oldest
    logic [3:0][3:0]  be_q;
    logic [2:0]       count_q;
    logic             busy_q, direct_q;    // a transaction; whose it is

    logic posted, push, pop, direct;
    assign posted = post_en && h_req && h_cmd == CmdMemWrite;
    assign push   = posted && count_q != 3'd4 && !hd_busy;
    // The master carries the processor's own cycle only when nothing is queued.
    assign direct = busy_q ? direct_q : count_q == 3'd0;
    logic ran_q, ran_mabort_q, ran_tabort_q;   // direct cycle done, waiting
    assign m_req  = busy_q || count_q != 3'd0
                    || (h_req && !posted && !ran_q && !(hd_busy && h_cmd[0]));
    assign pop    = !direct && (m_accept || (m_done && (m_mabort || m_tabort)));

    assign m_cmd   = direct ? h_cmd : CmdMemWrite;
    assign m_ad    = direct ? h_ad : {addr_q[0], 2'b00};
    assign m_be    = direct ? h_be : be_q[0];
    assign m_more  = !direct && burst_en && count_q >= 3'd2
                     && addr_q[1] == addr_q[0] + 30'd1;

    logic ran_now;
    assign ran_now   = direct && h_req && !posted && m_done;
    assign h_done    = push || ((ran_now || ran_q) && !hold);
    assign h_mabort  = !hold && (ran_now && m_mabort || ran_q && ran_mabort_q);
    assign h_tabort  = !hold && (ran_now && m_tabort || ran_q && ran_tabort_q);
    assign ev_mabort = !direct && m_done && m_mabort;
    assign ev_tabort = !direct && m_done && m_tabort;

    // Posted data as it is queued; a direct write's once, as it starts. The
    // special cycle's message is not the processor's data.
    assign hd_push = push || (m_req && !busy_q && direct && h_cmd[0]
                              && h_cmd != CmdSpecial);

    logic [2:0] tail;
    assign tail = count_q - 3'(pop);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr_q <= '0; be_q <= '0; count_q <= '0;
            busy_q <= 1'b0; direct_q <= 1'b0;
            ran_q <= 1'b0; ran_mabort_q <= 1'b0; ran_tabort_q <= 1'b0;
        end else begin
            if (!hold) ran_q <= 1'b0;
            else if (ran_now) begin
                ran_q <= 1'b1;
                ran_mabort_q <= m_mabort;
                ran_tabort_q <= m_tabort;
            end
            if (pop)
                for (int i = 0; i < 3; i++) begin
                    addr_q[i] <= addr_q[i+1];
                    be_q[i]   <= be_q[i+1];
                end
            if (push) begin
                addr_q[tail[1:0]] <= h_ad[31:2];
                be_q[tail[1:0]]   <= h_be;
            end
            count_q <= tail + 3'(push);
            if (m_done) busy_q <= 1'b0;
            else if (m_req) begin
                busy_q <= 1'b1;
                direct_q <= direct;
            end
        end
    end
endmodule
