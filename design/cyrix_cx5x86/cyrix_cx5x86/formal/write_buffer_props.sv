// With load bypass on, a load must still return the newest value stored: from
// memory, or forwarded from a posted store. Bytes, words and doublewords are
// mixed so that partial overlaps are covered.
module write_buffer_props (input logic clk);
    (* anyseq *) logic request_valid, request_write, data_ready, allow_post, serialize;
    (* anyseq *) logic [1:0] pick, pick_size, pick_lane;
    (* anyseq *) logic [31:0] value;
    (* anyconst *) logic [3:0] watched;      // one byte of four doublewords

    logic rst_n = 0;
    always @(posedge clk) rst_n <= 1'b1;

    logic [31:0] request_addr, request_wdata, data_addr, data_wdata, forward_data;
    logic [2:0] request_size, data_size;
    logic request_ready, empty, data_valid, data_write, forwarded;
    logic [7:0] memory, newest;

    // A request stays unchanged until it is accepted.
    logic held = 0, held_write, held_post;
    logic [1:0] held_pick, held_size, held_lane;
    logic [31:0] held_value;
    logic is_write, post, valid;
    logic [1:0] word, size_code, lane;
    assign is_write = held ? held_write : request_write;
    assign word = held ? held_pick : pick;
    assign size_code = held ? held_size : pick_size;
    assign lane = held ? held_lane : pick_lane;
    assign request_wdata = held ? held_value : value;
    assign post = held ? held_post : allow_post;
    assign valid = held || request_valid;

    // Naturally aligned accesses of 1, 2 or 4 bytes.
    assign request_size = size_code == 0 ? 3'd1 : size_code == 1 ? 3'd2 : 3'd4;
    assign request_addr = {28'h0001000, word,
                           size_code == 0 ? lane : size_code == 1 ? {lane[1], 1'b0} : 2'b00};

    intel_80486dx_write_buffer #(.LOAD_BYPASS(1'b1)) dut (
        .clk, .rst_n, .allow_post(post), .request_valid(valid), .request_write(is_write), .request_addr,
        .request_size, .request_wdata, .request_ready, .empty, .data_valid, .data_write, .data_addr,
        .data_size, .data_wdata, .data_ready, .serialize, .forwarded, .forward_data
    );

    // The watched byte's place within an access that covers it.
    function [0:0] covers;
        input [31:0] address;
        input [2:0] size;
        covers = address[3:2] == watched[3:2] && watched[1:0] >= address[1:0] &&
                 {1'b0, watched[1:0]} - {1'b0, address[1:0]} < size;
    endfunction

    logic [1:0] in_request, in_data;
    assign in_request = watched[1:0] - request_addr[1:0];
    assign in_data = watched[1:0] - data_addr[1:0];

    always @(posedge clk) begin
        if (!rst_n) begin
            held <= 1'b0;
            memory <= '0;
            newest <= '0;
        end else begin
            held <= valid && !request_ready;
            held_write <= is_write;
            held_pick <= word;
            held_size <= size_code;
            held_lane <= lane;
            held_value <= request_wdata;
            held_post <= post;
            if (data_valid && data_write && data_ready && covers(data_addr, data_size))
                memory <= data_wdata[8*in_data +: 8];
            if (valid && is_write && request_ready && covers(request_addr, request_size))
                newest <= request_wdata[8*in_request +: 8];
        end
    end

    always @(*) begin
        if (rst_n) begin
            if (valid && !is_write && request_ready && covers(request_addr, request_size))
                assert ((forwarded ? forward_data[8*in_request +: 8] : memory) == newest);
            if (empty) assert (memory == newest || (valid && is_write));
        end
    end
endmodule
