// Intel 240440-002 §6.3. Four in-order posted writes with empty-queue bypass.
module intel_80486dx_write_buffer #(
    // Cyrix 5x86: a load may pass posted stores, or take its value from one.
    parameter bit LOAD_BYPASS = 1'b0
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         allow_post,
    input  logic         request_valid,
    input  logic         request_write,
    input  logic [31:0]  request_addr,
    input  logic [2:0]   request_size,
    input  logic [31:0]  request_wdata,
    output logic         request_ready,
    output logic         empty,

    output logic         data_valid,
    output logic         data_write,
    output logic [31:0]  data_addr,
    output logic [2:0]   data_size,
    output logic [31:0]  data_wdata,
    input  logic         data_ready,

    input  logic         serialize,      // keep every access in program order
    output logic         forwarded,      // this load is answered from a posted store
    output logic [31:0]  forward_data
);
    // One posted store per slot, in three plain arrays: Yosys does not read an
    // array of packed structures correctly.
    logic [31:0] entry_address [4];
    logic [2:0] entry_size [4];
    logic [31:0] entry_value [4];
    logic [1:0] head, tail;
    logic [2:0] count;
    logic pop, push;

    logic may_pass, overlap, match, read_first, read_held, write_held;

    assign empty = count == 0;
    assign pop = !empty && data_valid && data_write && data_ready;
    assign push = allow_post && request_valid && request_write && request_ready && (!empty || !data_ready);

    // Compare doublewords of every posted store with the load. Addresses are
    // compared below 1 MB aliasing (bits 19:2). The newest exact match forwards.
    always_comb begin
        overlap = 1'b0;
        match = 1'b0;
        forward_data = '0;
        for (int i = 0; i < 4; i++) begin
            logic [1:0] slot;
            /* verilator lint_off UNUSEDSIGNAL */
            logic [31:0] store_end, load_end;
            /* verilator lint_on UNUSEDSIGNAL */
            slot = head + 2'(i);
            store_end = entry_address[slot] + 32'(entry_size[slot]) - 1;
            load_end = request_addr + 32'(request_size) - 1;
            if (3'(i) < count && entry_address[slot][19:2] <= load_end[19:2] &&
                request_addr[19:2] <= store_end[19:2]) begin
                overlap = 1'b1;
                match = entry_address[slot] == request_addr && entry_size[slot] == request_size;
                forward_data = entry_value[slot];
            end
        end
    end
    // The 640K to 1M device window always stays in program order.
    assign may_pass = LOAD_BYPASS && !serialize && request_valid && !request_write && !empty &&
                      !(request_addr >= 32'h000a_0000 && request_addr < 32'h0010_0000);
    assign forwarded = may_pass && match;
    // A request that has started on the bus is not replaced until it completes.
    assign read_first = read_held || (may_pass && !overlap && !write_held);

    assign data_valid = rst_n && (!empty || request_valid) && !(forwarded && !write_held && !read_held);
    assign data_write = read_first ? 1'b0 : !empty || request_write;
    assign data_addr = empty || read_first ? request_addr : entry_address[head];
    assign data_size = empty || read_first ? request_size : entry_size[head];
    assign data_wdata = empty || read_first ? request_wdata : entry_value[head];

    // Without bypass, pending writes drain before a read.
    assign request_ready = request_write && allow_post ? (count < 3'd4 || pop) :
                           forwarded || ((empty || read_first) && data_ready);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            read_held <= 1'b0;
            write_held <= 1'b0;
        end else begin
            read_held <= read_first && data_valid && !data_ready;
            write_held <= data_valid && data_write && !data_ready;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count <= '0;
            head <= '0;
            tail <= '0;
        end else begin
            count <= count + {2'b0, push} - {2'b0, pop};
            if (pop) head <= head + 2'd1;
            if (push) begin
                entry_address[tail] <= request_addr;
                entry_size[tail] <= request_size;
                entry_value[tail] <= request_wdata;
                tail <= tail + 2'd1;
            end
        end
    end
endmodule
