// The buffer delivers the instruction object bit by bit, whatever the timing of memory and
// decoder: any bit of the object, watched while it is in the window, has its value.
//
// Task prove shows the control part, task data the values. Task data may assume the
// control part, because that does not depend on it.
`ifdef DATA
`define CONTROL assume
`else
`define CONTROL assert
`endif
module intel_43201_fetch_props (
    input logic        clk,
    input logic        rst_n,
    input logic        restart,
    input logic [15:0] ip,
    input logic        req_ready,
    input logic        rsp_valid,
    input logic [31:0] rsp_data,
    input logic [2:0]  rsp_bytes,
    input logic        rsp_error,
    input logic [4:0]  take
);
    logic        req, at_end, bus_error;
    logic [12:0] req_addr;
    logic [31:0] window;
    logic [6:0]  avail;

    logic        f_busy, f_drop;
    logic [12:0] f_addr;
    logic [3:0]  f_skip;
    logic [63:0] f_buf;

    intel_43201_fetch dut (
        .f_busy_o(f_busy), .f_drop_o(f_drop), .f_addr_o(f_addr), .f_skip_o(f_skip), .f_buf_o(f_buf),
        .clk, .rst_n, .restart_i(restart), .ip_i(ip), .req_o(req), .req_ready_i(req_ready),
        .req_addr_o(req_addr), .rsp_valid_i(rsp_valid), .rsp_data_i(rsp_data), .rsp_bytes_i(rsp_bytes),
        .rsp_error_i(rsp_error), .window_o(window), .avail_o(avail), .end_o(at_end),
        .bus_error_o(bus_error), .take_i(take));

    // One bit of the object, and the length of the object in bytes
    (* anyconst *) logic [15:0] bit_at;
    (* anyconst *) logic        bit_value;
    (* anyconst *) logic [13:0] size;

    logic        started = 1'b0;
    logic        pending = 1'b0, stale = 1'b0, running = 1'b0;
    logic        error_seen = 1'b0;        // an answer of this stream was a bus error
    logic [12:0] pending_addr = 13'd0;
    logic [16:0] head = 17'd0;             // position of window bit 0
    logic [16:0] distance;
    logic [16:0] next_bit;                 // first bit that was not received yet
    logic [13:0] room;
    logic [2:0]  expected;

    assign distance = {1'b0, bit_at} - head;
    assign next_bit = head + {10'd0, avail};
    assign room     = size - {1'b0, pending_addr};
    assign expected = (size <= {1'b0, pending_addr}) ? 3'd0 : (room >= 14'd4) ? 3'd4 : room[2:0];

    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (!rst_n) begin
            pending <= 1'b0; stale <= 1'b0; running <= 1'b0; error_seen <= 1'b0;
        end else begin
            if (req && req_ready) begin
                pending <= 1'b1; pending_addr <= req_addr;
            end else if (rsp_valid) pending <= 1'b0;
            if (restart) begin
                running <= 1'b1;
                error_seen <= 1'b0;
                head    <= {1'b0, ip};
                stale   <= pending && !rsp_valid;
            end else begin
                head <= head + {12'd0, take};
                if (rsp_valid) stale <= 1'b0;
                if (rsp_valid && rsp_error && !stale) error_seen <= 1'b1;
            end
        end
    end

    always_comb begin
        assume (rst_n == started);
        // Also an object that is longer than instructions can reach
        assume (size <= 14'd8200);
        assume (!rsp_valid || pending);
        assume ({2'b00, take} <= avail);
        if (restart) assume (take == 5'd0);
        if (rsp_valid && !rsp_error) begin
            // Any part of it, an odd number only at the end of the object
            assume (rsp_bytes <= expected);
            assume (rsp_bytes != 3'd0 || expected == 3'd0);
            assume (!rsp_bytes[0] || rsp_bytes == expected);
            for (int i = 0; i < 4; i++)
                if (bit_at[15:3] == pending_addr + 13'(i) && pending_addr <= 13'd8191 - 13'(i) && 3'(i) < rsp_bytes)
                    assume (rsp_data[8*i + 32'(bit_at[2:0])] == bit_value);
        end

        if (started) begin
            // Properties
            for (int i = 0; i < 32; i++) if (7'(i) >= avail) `CONTROL (!window[i]);
            `CONTROL (bus_error == error_seen);
            `CONTROL (avail <= 7'd64);
            `CONTROL (!req || (!pending && !req_addr[0]));
            // It stops only at the end of the object, and then has everything before it
            if (running && at_end) `CONTROL (next_bit >= {size, 3'b000} || next_bit == 17'd65536);
            if (running) `CONTROL (next_bit <= {size, 3'b000} || avail == 7'd0);
            // It always gets on: nothing to wait for means a request
            if (running && !restart && !at_end && !bus_error && avail < 7'd28) `CONTROL (req || pending);

            // Needed for the induction
            `CONTROL (f_busy == pending && f_drop == stale);
            `CONTROL (!stale || pending);
            `CONTROL (running || (at_end && !pending));
            `CONTROL (!bus_error || !pending);
            `CONTROL (!at_end || !pending || stale);
            if (pending && !stale) `CONTROL (pending_addr == f_addr);
            `CONTROL (!pending || avail <= 7'd32);
            `CONTROL (!f_addr[0] || at_end);
            for (int i = 32; i < 64; i++) if (7'(i) >= avail) `CONTROL (!f_buf[i]);
            `CONTROL (f_skip == 4'd0 || (avail == 7'd0 && head[3:0] == f_skip) || at_end);
            if (running && !at_end)
                `CONTROL (next_bit == {1'b0, f_addr, 3'b000} + {13'd0, f_skip});
            `CONTROL (next_bit <= 17'd65536 || !running);
`ifdef DATA
            if (running && distance < {10'd0, avail} && distance < 17'd32)
                assert (window[distance[4:0]] == bit_value);
            if (running && distance < {10'd0, avail}) assert (f_buf[distance[5:0]] == bit_value);
`endif
        end
    end

    always_ff @(posedge clk) begin
        cover (started && running && avail == 7'd64);
        cover (started && at_end && avail == 7'd8 && next_bit == 17'd65528);
        cover (started && next_bit == 17'd65536 && avail == 7'd16);
        cover (started && stale && rsp_valid && !restart);
        cover (started && bus_error && avail != 7'd0);
        cover (started && running && distance < {10'd0, avail} && bit_value && head[3:0] == 4'd7);
    end
endmodule
