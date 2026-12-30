// iAPX 43201 instruction fetch: a 64-bit buffer between the instruction object and the
// decoder. Asks for up to 4 bytes at a time from even addresses, ahead of the decoder.
// Source: 171860-004 pp.2-4, 7-2, 7-26, 9-49; 43202 memory_accesses.md section 3.
module intel_43201_fetch (
`ifdef FORMAL
    output logic         f_busy_o,
    output logic         f_drop_o,
    output logic [12:0]  f_addr_o,
    output logic [3:0]   f_skip_o,
    output logic [63:0]  f_buf_o,
`endif
    input  logic         clk,
    input  logic         rst_n,

    input  logic         restart_i,        // continue at bit ip_i of the instruction object
    input  logic [15:0]  ip_i,

    // Read requests. Each is answered once, in order. A request is held until ready.
    output logic         req_o,
    input  logic         req_ready_i,
    output logic [12:0]  req_addr_o,       // byte in the object, even
    input  logic         rsp_valid_i,
    input  logic [31:0]  rsp_data_i,       // first byte in bits 7:0
    input  logic [2:0]   rsp_bytes_i,      // 0: the object ends here. Odd only for its last byte
    input  logic         rsp_error_i,      // bus error: no data

    // To the decoder
    output logic [31:0]  window_o,         // next bit is bit 0; bits that are not there are 0
    output logic [6:0]   avail_o,          // 0 to 64
    output logic         end_o,            // nothing follows the bits in the buffer
    output logic         bus_error_o,
    input  logic [4:0]   take_i
);

    logic [63:0] buf_q;
    logic [6:0]  count_q;
    logic [12:0] addr_q;
    logic [3:0]  skip_q;                   // bits before the first instruction
    logic        end_q, error_q;
    logic        busy_q;                   // request accepted, answer missing
    logic        drop_q;                   // that answer belongs to the stream before a restart

    logic [31:0] data;
    logic [2:0]  bytes;
    logic [5:0]  bits;
    logic [63:0] rest;
    logic [6:0]  left;
    logic [13:0] after;                    // next address
    logic        accept;
    logic        unused;

`ifdef FORMAL
    assign f_busy_o = busy_q;
    assign f_drop_o = drop_q;
    assign f_addr_o = addr_q;
    assign f_skip_o = skip_q;
    assign f_buf_o  = buf_q;
`endif

    assign unused      = ip_i[3];
    assign window_o    = buf_q[31:0];
    assign avail_o     = count_q;
    assign end_o       = end_q;
    assign bus_error_o = error_q;

    // Never more than one request at a time, and only if its data will fit.
    assign req_o      = rst_n && !busy_q && !end_q && !error_q && count_q <= 7'd32 && !restart_i;
    assign req_addr_o = addr_q;

    always_comb begin
        bytes = (addr_q == 13'd8190 && rsp_bytes_i > 3'd2) ? 3'd2 : rsp_bytes_i;
        // Bytes that were not delivered count as 0
        for (int i = 0; i < 4; i++)
            data[8*i +: 8] = (3'(i) < bytes) ? rsp_data_i[8*i +: 8] : 8'd0;
        data   = data >> skip_q;
        bits   = {bytes, 3'b000};
        bits   = (bits > {2'b00, skip_q}) ? bits - {2'b00, skip_q} : 6'd0;
        after  = {1'b0, addr_q} + {11'd0, bytes};
        accept = busy_q && rsp_valid_i && !drop_q && !rsp_error_i;
        rest   = buf_q >> take_i;
        left   = count_q - {2'b00, take_i};
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            buf_q   <= 64'd0;
            count_q <= 7'd0;
            addr_q  <= 13'd0;
            skip_q  <= 4'd0;
            end_q   <= 1'b1;               // idle until the first restart
            error_q <= 1'b0;
            busy_q  <= 1'b0;
            drop_q  <= 1'b0;
        end else begin
            if (req_o && req_ready_i) busy_q <= 1'b1;
            else if (rsp_valid_i) begin
                busy_q <= 1'b0;
                drop_q <= 1'b0;
            end

            if (restart_i) begin
                buf_q   <= 64'd0;
                count_q <= 7'd0;
                addr_q  <= {ip_i[15:4], 1'b0};
                skip_q  <= ip_i[3:0];
                end_q   <= 1'b0;
                error_q <= 1'b0;
                drop_q  <= busy_q && !rsp_valid_i;
            end else begin
                buf_q   <= accept ? rest | ({32'd0, data} << left) : rest;
                count_q <= accept ? left + {1'b0, bits} : left;
                if (accept) begin
                    skip_q <= 4'd0;
                    addr_q <= after[12:0];
                    // Bit 65535 is the last one that can be addressed [p.7-2]
                    end_q  <= bytes == 3'd0 || bytes[0] || after[13];
                end
                if (busy_q && rsp_valid_i && !drop_q && rsp_error_i) error_q <= 1'b1;
            end
        end
    end

endmodule
