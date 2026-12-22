// Intel 241428-003, tables 6-10/6-12. Non-pipelined code reads only.
module p5_code_read (
    input  logic         clk, rst_n,
    input  logic         req_valid,
    output logic         req_ready,
    input  logic [31:3]  req_addr,
    input  logic         req_cacheable,
    output logic         ads_n, cache_n,
    output logic [31:3]  addr,
    output logic [7:0]   be_n,
    input  logic         brdy_n, ken_n,
    input  logic [63:0]  data_in,
    output logic         done, line_valid,
    output logic [255:0] line_data
);
    typedef enum logic [1:0] { IDLE, T1, T2 } state_t;
    state_t state;
    logic [1:0] beat;
    logic [1:0] slot;

    assign req_ready = state == IDLE;
    assign ads_n = state != T1;
    assign be_n = 8'h00;
    // Only the first address goes on the bus. Reorder data at the receiver.
    assign slot = addr[4:3] ^ beat;

    // ASSUMPTION: synchronous internal reset, one outstanding read and
    // an always-ready consumer of the registered completion pulse.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            addr <= '0;
            cache_n <= 1'b1;
            beat <= '0;
            done <= 1'b0;
            line_valid <= 1'b0;
        end else begin
            done <= 1'b0;
            line_valid <= 1'b0;
            case (state)
                IDLE: if (req_valid) begin
                    addr <= req_addr;
                    cache_n <= !req_cacheable;
                    beat <= '0;
                    state <= T1;
                end
                T1: state <= T2;
                T2: if (!brdy_n) begin
                    case (slot)
                        0: line_data[63:0]    <= data_in;
                        1: line_data[127:64]  <= data_in;
                        2: line_data[191:128] <= data_in;
                        3: line_data[255:192] <= data_in;
                    endcase
                    // No NA#: only the first BRDY# can convert to a fill.
                    if (beat == 3 || (beat == 0 && (cache_n || ken_n))) begin
                        done <= 1'b1;
                        line_valid <= beat == 3;
                        state <= IDLE;
                    end else begin
                        beat <= beat + 1'b1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
