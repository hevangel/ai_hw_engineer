`timescale 1ns/1ps
// CPU to main memory posted write buffer (82434LX data sheet 3.2.15): four
// dwords between the second level cache and the DRAM port, so evicted lines
// queue behind the processor's writes. With posting on (53h bit 0) a write ends
// at once. The data itself waits in the 82423TX's memory post buffer, taken from
// HD with hm_push; this block keeps addresses and byte enables in the same
// order. A read waits until the buffer is empty, or, with read-around-write
// (bit 3), goes ahead of writes to other lines. A PCI master's access (thru)
// is never posted and waits until the buffer is empty.
// ASSUMPTION: A21 (spec): depth, line-wide matching and the PCI rule.
module cdc_mpost (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        raw_en,       // read around write
    input  wire logic        thru,         // the access is a PCI master's
    output logic             empty,
    // processor side, held until done
    input  wire logic        h_req,
    input  wire logic        h_we,
    input  wire logic [31:2] h_addr,
    input  wire logic [2:0]  h_row,
    input  wire logic [3:0]  h_be,
    output logic             h_done,
    // DRAM port
    output logic             d_req,
    output logic             d_we,
    output logic [31:2]      d_addr,
    output logic [2:0]       d_row,
    output logic [3:0]       d_be,
    output logic             d_thru,       // the access is the PCI master's
    input  wire logic        d_done,
    // the 82423TX takes HD into its memory post buffer this clock
    output logic             hm_push
);
    logic [3:0][29:0] addr_q;              // [0] is the oldest
    logic [3:0][2:0]  row_q;
    logic [3:0][3:0]  be_q;
    logic [2:0]       count_q;
    logic             busy_q, direct_q;    // an access; whose it is

    logic match;                           // a queued write to the line read
    always_comb begin
        match = 1'b0;
        for (int i = 0; i < 4; i++)
            if (3'(i) < count_q && addr_q[i][29:2] == h_addr[31:4]) match = 1'b1;
    end

    logic postable, push, direct_ok, direct, pop;
    assign postable  = post_en && h_req && h_we && !thru;
    assign push      = postable && count_q != 3'd4;
    assign direct_ok = h_req && !postable
                       && (count_q == 3'd0
                           || (raw_en && !h_we && !thru && !match));
    assign direct    = busy_q ? direct_q : direct_ok;
    assign empty     = count_q == 3'd0;

    assign d_req   = busy_q || direct_ok || !empty;
    assign d_we    = direct ? h_we : 1'b1;
    assign d_addr  = direct ? h_addr : addr_q[0];
    assign d_row   = direct ? h_row : row_q[0];
    assign d_be    = direct ? h_be : be_q[0];
    assign d_thru  = direct && thru;
    // queued as posted, or once as a write that is not posted starts
    assign hm_push = push || (!busy_q && direct_ok && h_we && !thru);
    assign pop     = !direct && d_done;
    assign h_done  = push || (direct && d_done);

    logic [2:0] tail;
    assign tail = count_q - 3'(pop);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr_q <= '0; row_q <= '0; be_q <= '0; count_q <= '0;
            busy_q <= 1'b0; direct_q <= 1'b0;
        end else begin
            if (pop)
                for (int i = 0; i < 3; i++) begin
                    addr_q[i] <= addr_q[i+1];
                    row_q[i]  <= row_q[i+1];
                    be_q[i]   <= be_q[i+1];
                end
            if (push) begin
                addr_q[tail[1:0]] <= h_addr;
                row_q[tail[1:0]]  <= h_row;
                be_q[tail[1:0]]   <= h_be;
            end
            count_q <= tail + 3'(push);
            if (d_done) busy_q <= 1'b0;
            else if (d_req) begin
                busy_q <= 1'b1;
                direct_q <= direct;
            end
        end
    end

`ifdef FORMAL
    // One dword, any one: memory below the buffer is followed, and the queued
    // writes on top of it are always what the processor last wrote.
    (* anyconst *) logic [31:2] f_w;
    (* anyconst *) logic [31:0] f_init;
    logic [31:0] f_ref, f_mem, f_view;
    logic        f_started = 1'b0, f_past = 1'b0;

    // HD while the processor or the SRAMs drive it for this access, and the
    // PCI master's data; then the 82423TX's memory post buffer.
    (* anyseq *) logic [31:0] f_hd, f_pci;
    logic [3:0][31:0] f_data;
    logic [2:0]       f_n;
    logic             f_pop;
    logic [31:0]      f_md;
    assign f_pop = d_done && d_we && !d_thru;
    assign f_md  = d_thru ? f_pci : f_data[0];
    always_ff @(posedge clk) begin
        if (!rst_n) f_n <= '0;
        else begin
            if (f_pop)
                for (int i = 0; i < 3; i++) f_data[i] <= f_data[i+1];
            if (hm_push) f_data[2'(f_n - 3'(f_pop))] <= f_hd;
            f_n <= f_n + 3'(hm_push) - 3'(f_pop);
        end
    end
    always_ff @(posedge clk) f_started <= 1'b1;
    always_ff @(posedge clk) f_past <= rst_n;

    function automatic logic [31:0] f_merge(input logic [31:0] old, neu,
                                            input logic [3:0] en);
        for (int i = 0; i < 4; i++)
            f_merge[8*i +: 8] = en[i] ? neu[8*i +: 8] : old[8*i +: 8];
    endfunction

    always_comb begin
        f_view = f_mem;
        for (int i = 0; i < 4; i++)
            if (3'(i) < count_q && addr_q[i] == f_w)
                f_view = f_merge(f_view, f_data[i], be_q[i]);
    end

    always_comb begin
        assume (rst_n == f_started);
        if (!d_req) assume (!d_done);
        if (d_req && !busy_q) assume (!d_done);      // DRAM takes clocks
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            f_ref <= f_init; f_mem <= f_init;
        end else begin
            if (d_done && d_we && d_addr == f_w)
                f_mem <= f_merge(f_mem, f_md, d_be);
            if (h_done && h_we && h_addr == f_w)
                f_ref <= f_merge(f_ref, thru ? f_pci : f_hd, h_be);
        end
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // the settings are changed by a processor cycle of their own
        if ($past(h_req && !h_done)) assume ($stable({post_en, raw_en}));
        if ($past(h_req && !h_done))
            assume (h_req && $stable({thru, h_we, h_addr, h_row, h_be, f_hd,
                                      f_pci}));
    end

    always_comb if (rst_n) begin
        assert (count_q <= 3'd4);
        assert (f_view == f_ref);
        // the buffer in the 82423TX holds the queue's data, and that of a
        // write going on that was not queued
        assert (f_n == count_q + 3'(busy_q && direct_q && h_we && !thru));
        if (busy_q && direct_q && h_we && !thru) assert (f_data[0] == f_hd);
        if (busy_q && !direct_q) assert (!empty);
        if (busy_q && direct_q) begin
            assert (h_req);
            if (h_we) assert (empty && (!post_en || thru));
            else assert (!match);
            if (thru) assert (empty);
        end
        // a PCI master's access ends with everything before it in memory
        if (h_done && thru) assert (empty);
        // a read sees the last value written
        if (h_done && !h_we && h_addr == f_w) assert (f_mem == f_ref);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // the DRAM port's request is held until done
        if ($past(d_req && !d_done))
            assert (d_req && $stable({d_we, d_addr, d_row, d_be, d_thru}));
        cover (count_q == 3'd4);
        cover (h_done && !h_we && !empty);        // read around write
    end
`endif
endmodule
