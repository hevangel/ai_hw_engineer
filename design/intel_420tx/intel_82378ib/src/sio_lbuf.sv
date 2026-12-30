// The 8-byte DMA/ISA master line buffer (data book 5.6.1, 5.6.3): assembles
// memory writes to PCI and disassembles memory reads from it. In single
// transaction mode it holds one access, which makes writes posted.
`default_nettype none
module sio_lbuf (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        wide,         // 8-byte mode (40h bit 0 or 1)
    input  wire logic        release_bus,  // the ISA bus changed owner: flush
    input  wire logic        invalidate,   // a PCI write was accepted
    output logic             pending,      // writes or cycles outstanding
    output logic             flushing,     // PCI accesses are retried

    // DMA or ISA master side: one byte or word, held until done
    input  wire logic        req,
    input  wire logic        we,
    input  wire logic [31:2] addr,
    input  wire logic [3:0]  be,
    input  wire logic [31:0] wdata,
    output logic             done,
    output logic [31:0]      rdata,

    // PCI master side
    output logic             p_req,
    output logic             p_we,
    output logic [31:0]      p_addr,
    output logic [3:0]       p_be,
    output logic [31:0]      p_wdata,
    input  wire logic        p_done,
    input  wire logic [31:0] p_rdata
);
    typedef enum logic [1:0] {B_IDLE, B_FLUSH, B_FILL} state_t;
    state_t      state;
    logic [31:3] line;
    logic [7:0]  valid;                    // bytes held
    logic [63:0] data;
    logic        dirty, due, half, dead;

    logic [7:0] want;
    logic       hit, clash;
    assign want  = addr[2] ? {be, 4'h0} : {4'h0, be};
    assign hit   = line == addr[31:3];
    assign clash = dirty && (!hit || (valid & want) != 8'h00);

    assign pending  = state != B_IDLE || dirty;
    assign flushing = state == B_FLUSH || due;

    assign p_req   = state != B_IDLE && !p_done;
    assign p_we    = state == B_FLUSH;
    assign p_addr  = {line, half, 2'b00};
    assign p_wdata = half ? data[63:32] : data[31:0];
    assign p_be    = state == B_FLUSH ? (half ? valid[7:4] : valid[3:0])
                     : (wide ? 4'hF : be);

    always_ff @(posedge clk) begin
        done <= 1'b0;
        if (!rst_n) begin
            state <= B_IDLE; line <= 29'h0; valid <= 8'h00; data <= 64'h0;
            dirty <= 1'b0; due <= 1'b0; half <= 1'b0; dead <= 1'b0;
            rdata <= 32'h0;
        end else begin
            // read data goes stale with a PCI write; writes stay
            if (invalidate) begin
                if (state == B_FILL) dead <= 1'b1;
                else if (!dirty) valid <= 8'h00;
            end
            if (release_bus && dirty) due <= 1'b1;
            unique case (state)
                B_IDLE: if (dirty && (due || valid == 8'hFF)) begin
                    state <= B_FLUSH;
                    due <= 1'b1;
                    half <= valid[3:0] == 4'h0;
                end else if (req && !done) begin
                    if (we) begin
                        if (clash) due <= 1'b1;
                        else begin
                            line <= addr[31:3];
                            valid <= (dirty ? valid : 8'h00) | want;
                            for (int i = 0; i < 4; i++)
                                if (be[i])
                                    data[8*(i + 4*int'(addr[2])) +: 8]
                                        <= wdata[8*i +: 8];
                            dirty <= 1'b1;
                            due <= !wide;
                            done <= 1'b1;
                        end
                    end else if (dirty) due <= 1'b1;
                    else if (hit && (valid & want) == want && !invalidate) begin
                        rdata <= addr[2] ? data[63:32] : data[31:0];
                        valid <= valid & ~want;      // disassembled bytes go
                        done <= 1'b1;
                    end else begin
                        line <= addr[31:3];
                        valid <= 8'h00;
                        dead <= 1'b0;
                        half <= wide ? 1'b0 : addr[2];
                        state <= B_FILL;
                    end
                end
                B_FLUSH: if (p_done) begin
                    if (!half && valid[7:4] != 4'h0) half <= 1'b1;
                    else begin
                        state <= B_IDLE;
                        valid <= 8'h00;
                        dirty <= 1'b0;
                        due <= 1'b0;
                    end
                end
                B_FILL: if (p_done) begin
                    if (half) data[63:32] <= p_rdata;
                    else data[31:0] <= p_rdata;
                    if (wide && !half) half <= 1'b1;
                    else begin
                        // stale data is fetched again
                        if (!dead && !invalidate)
                            valid <= wide ? 8'hFF : want;
                        state <= B_IDLE;
                    end
                end
                default: state <= B_IDLE;
            endcase
        end
    end
`ifdef FORMAL
    // only dirty data is ever written out
    always @(posedge clk)
        if (rst_n && state == B_FLUSH) assert (dirty);
    // and dirty data is never empty, nor the half being written
    always @(posedge clk)
        if (rst_n) begin
            if (dirty) assert (valid != 8'h00);
            if (state == B_FLUSH)
                assert ((half ? valid[7:4] : valid[3:0]) != 4'h0);
            if (state == B_FILL) assert (!dirty);
        end
`endif
endmodule
`default_nettype wire
