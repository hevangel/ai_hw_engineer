// Direct-mapped second-level cache controller: 32-byte lines, 256 KB to 2 MB
// (51h bits 1-0), write-back or write-through (52h bit 0), external tag and
// data SRAM. Enable and initialisation modes come from 50h bits 7-6.
// no_alloc marks a PCI initiator's access: it is served from a line that hits
// (so write-back data stays visible to DMA) and never allocates one.
`default_nettype none
module amd640_l2 (
    input  wire logic          clk,
    input  wire logic          rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    // verilator lint_on UNUSEDSIGNAL

    // processor side, one 64-bit word per request
    input  wire logic          req,
    input  wire logic          we,
    input  wire logic          cacheable,
    input  wire logic          write_protect,
    input  wire logic          no_alloc,
    input  wire logic [31:0]   addr,
    input  wire logic [7:0]    be,
    input  wire logic [63:0]   wdata,
    output logic               ack,
    output logic [63:0]        rdata,

    // tag SRAM: synchronous write, combinational read
    output logic [15:0]        tag_index,
    output logic               tag_we,
    output logic [15:0]        tag_wdata,   // {valid, dirty, addr[31:18]}
    input  wire logic [15:0]   tag_rdata,

    // data SRAM: 64-bit words, combinational read
    output logic [17:0]        data_index,
    output logic [7:0]         data_we,
    output logic [63:0]        data_wdata,
    input  wire logic [63:0]   data_rdata,

    // memory side
    output logic               mem_req,
    output logic               mem_we,
    output logic [31:0]        mem_addr,
    output logic [7:0]         mem_be,
    output logic [63:0]        mem_wdata,
    input  wire logic          mem_ack,
    input  wire logic [63:0]   mem_rdata
);
    typedef enum logic [2:0] {IDLE, LOOKUP, EVICT, FILL, THRU, DONE} state_t;
    state_t state;
    logic [1:0] beat;
    logic       enabled, initing, wt;
    logic [15:0] index_mask;
    logic [13:0] tag_mask;

    assign enabled = cfg[8*'h50+6 +: 2] == 2'b10;
    assign initing = cfg[8*'h50+6 +: 2] == 2'b01;
    assign wt      = cfg[8*'h52];
    // 8K, 16K, 32K or 64K lines.
    assign index_mask = 16'h1FFF | (16'hFFFF >> (3'd3 - {1'b0, cfg[8*'h51 +: 2]}));
    // Address bits below the cache size are index, not tag.
    assign tag_mask = 14'h3FFF << cfg[8*'h51 +: 2];
    assign tag_index  = addr[20:5] & index_mask;

    logic use_cache, valid, dirty, hit;
    logic [13:0] atag, stag;
    assign atag  = addr[31:18] & tag_mask;
    assign stag  = tag_rdata[13:0] & tag_mask;
    assign valid = tag_rdata[15];
    assign dirty = tag_rdata[14];
    assign hit   = valid && stag == atag;
    assign use_cache = enabled && cacheable;

    logic [31:0] victim_addr;
    assign victim_addr = {stag, 18'h0} | {11'h0, tag_index, 5'h0};

    always_comb begin
        tag_we     = 1'b0;
        tag_wdata  = {1'b1, 1'b0, atag};
        data_index = {tag_index, addr[4:3]};
        data_we    = 8'h00;
        data_wdata = wdata;
        mem_req    = 1'b0;
        mem_we     = 1'b0;
        mem_addr   = addr;
        mem_be     = 8'hFF;
        mem_wdata  = wdata;
        unique case (state)
            LOOKUP: if (initing) begin                   // invalidate the line
                tag_we    = 1'b1;
                tag_wdata = 16'h0;
            end else if (use_cache && hit && we && !write_protect) begin
                data_we   = be;
                tag_we    = !wt && !no_alloc;
                tag_wdata = {1'b1, 1'b1, atag};
            end
            EVICT: begin
                data_index = {tag_index, beat};
                mem_req    = 1'b1;
                mem_we     = 1'b1;
                mem_addr   = victim_addr | {27'h0, beat, 3'h0};
                mem_wdata  = data_rdata;
            end
            FILL: begin
                data_index = {tag_index, beat};
                mem_req    = 1'b1;
                mem_addr   = {addr[31:5], beat, 3'h0};
                data_we    = mem_ack ? 8'hFF : 8'h00;
                data_wdata = mem_rdata;
                tag_we     = mem_ack && beat == 2'd3;
            end
            THRU: begin
                mem_req = 1'b1;
                mem_we  = we;
                mem_be  = be;
            end
            default: ;
        endcase
    end

    assign ack = state == DONE;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; beat <= 2'd0; rdata <= 64'h0;
        end else begin
            unique case (state)
                IDLE: if (req) state <= LOOKUP;
                LOOKUP: begin
                    beat <= 2'd0;
                    if (!use_cache) state <= THRU;
                    else if (hit) begin
                        if (!we) begin rdata <= data_rdata; state <= DONE; end
                        else state <= (wt || write_protect || no_alloc) ? THRU : DONE;
                    end else if (we || no_alloc) state <= THRU; // no write allocate
                    else state <= (valid && dirty) ? EVICT : FILL;
                end
                EVICT: if (mem_ack) begin
                    beat <= beat + 2'd1;
                    if (beat == 2'd3) state <= FILL;
                end
                FILL: if (mem_ack) begin
                    beat <= beat + 2'd1;
                    if (beat == addr[4:3]) rdata <= mem_rdata;
                    if (beat == 2'd3) state <= DONE;
                end
                THRU: if (mem_ack) begin
                    if (!we) rdata <= mem_rdata;
                    state <= DONE;
                end
                DONE: state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
