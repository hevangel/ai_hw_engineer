// Intel 240440-002 §6.3. Four in-order posted writes with empty-queue bypass.
module intel_80486dx_write_buffer (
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
    input  logic         data_ready
);
    typedef struct packed {
        logic [31:0] address;
        logic [2:0] size;
        logic [31:0] value;
    } write_t;

    write_t entries [4];
    write_t head_entry;
    logic [1:0] head, tail;
    logic [2:0] count;
    logic pop, push;

    assign empty = count == 0;
    assign head_entry = entries[head];
    assign data_valid = rst_n && (!empty || request_valid);
    assign data_write = !empty || request_write;
    assign data_addr = empty ? request_addr : head_entry.address;
    assign data_size = empty ? request_size : head_entry.size;
    assign data_wdata = empty ? request_wdata : head_entry.value;
    assign pop = !empty && data_ready;
    assign push = allow_post && request_valid && request_write && request_ready && (!empty || !data_ready);

    // Until the unified cache supplies hit status, drain pending writes before
    // a read. The conditional read-miss bypass belongs in the cache arbiter.
    assign request_ready = request_write && allow_post ? (count < 3'd4 || pop) : (empty && data_ready);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count <= '0;
            head <= '0;
            tail <= '0;
        end else begin
            count <= count + {2'b0, push} - {2'b0, pop};
            if (pop) head <= head + 2'd1;
            if (push) begin
                entries[tail] <= {request_addr, request_size, request_wdata};
                tail <= tail + 2'd1;
            end
        end
    end
endmodule
