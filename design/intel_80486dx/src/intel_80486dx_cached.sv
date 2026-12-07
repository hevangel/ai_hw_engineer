// Pipelined i486DX with one unified L1 and a word-transaction memory port.
module intel_80486dx_cached #(
    parameter logic [7:0] STEPPING = 8'h00
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         flush_l1,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,

    output logic         retire,
    output logic [31:0]  retire_ip,
    output logic         halted,
    output logic         unsupported,
    output logic         agi_stall,
    output logic [31:0]  eip,
    output logic [15:0]  cs,
    output logic [31:0]  eflags,
    output logic [31:0]  cr0,
    output logic [255:0] registers
);
    logic fetch_valid, fetch_ready, data_valid, data_write, data_ready;
    logic [31:0] fetch_rdata, data_addr, data_wdata, data_rdata;
    logic [31:2] fetch_word_addr;
    logic [1:0] unused_fetch_low;
    logic [2:0] data_size;
    logic rsp_ready, rsp_data_port, data_word_ready;
    logic [31:0] rsp_rdata, first_word;
    logic [31:2] data_word_addr;
    logic [7:0] lanes;
    logic [63:0] store_words;
    logic crosses_word, second_word;

    intel_80486dx #(.STEPPING(STEPPING)) pipeline (.fetch_addr({fetch_word_addr, unused_fetch_low}), .*);

    assign data_word_addr = data_addr[31:2] + 30'(second_word);
    assign lanes = ((8'd1 << data_size) - 8'd1) << data_addr[1:0];
    assign crosses_word = |lanes[7:4];
    assign store_words = {32'b0, data_wdata} << {data_addr[1:0], 3'b000};
    assign data_word_ready = rsp_ready && rsp_data_port;
    assign data_ready = data_word_ready && (!crosses_word || second_word);
    assign data_rdata = 32'((second_word ? {rsp_rdata, first_word} : {32'b0, rsp_rdata})
                      >> {data_addr[1:0], 3'b000});
    assign fetch_ready = rsp_ready && !rsp_data_port;
    assign fetch_rdata = rsp_rdata;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            second_word <= 1'b0;
            first_word <= '0;
        end else if (data_word_ready) begin
            second_word <= crosses_word && !second_word;
            first_word <= rsp_rdata;
        end
    end

    intel_80486dx_l1 l1 (
        .cache_disable(cr0[30]), .no_write_through(cr0[29]),
        .req_valid(data_valid || fetch_valid), .req_data(data_valid),
        .req_addr(data_valid ? data_word_addr : fetch_word_addr),
        .req_write(data_valid && data_write),
        .req_be(data_valid ? (second_word ? lanes[7:4] : lanes[3:0]) : 4'b1111),
        .req_wdata(second_word ? store_words[63:32] : store_words[31:0]),
        .*
    );
endmodule
