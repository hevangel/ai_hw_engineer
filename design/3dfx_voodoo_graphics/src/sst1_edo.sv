// One 64-bit EDO bank. Latch the request at grant and return it four
// edges later. The caller holds the host transaction until completion.
module sst1_edo (
    input logic clk, rst_n, refresh,
    input logic valid,
    input logic [17:0] addr,
    input logic [7:0] lanes,
    input logic [63:0] wdata,
    output logic ready,
    input logic fetch,
    input logic [17:0] fetch_addr,
    output logic fetched, overflow,
    output logic [17:0] fetched_addr,
    output logic [8:0] ma,
    output logic ras_n, we_n, oe_n,
    output logic [7:0] cas_n,
    output logic [63:0] dq_out,
    output logic dq_oe
);
    typedef enum logic [2:0] {IDLE, ROW, COLUMN, ACCESS, SAMPLE, PRECHARGE} phase_t;
    phase_t phase;
    logic [8:0] refresh_row, timer;
    logic refreshing, display, due, grant, dequeue, enqueue;
    logic [7:0] mask;
    logic [17:0] queue [0:3];
    logic [1:0] head, tail;
    logic [2:0] used;
    assign due = refresh && &timer;
    assign grant = rst_n && phase == IDLE && (due || used != 0 || valid);
    assign dequeue = grant && !due && used != 0;
    assign enqueue = fetch && (used < 4 || dequeue);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            refresh_row <= 0; timer <= 0;
            refreshing <= 0; display <= 0; mask <= 0;
            head <= 0; tail <= 0; used <= 0; overflow <= 0;
            fetched_addr <= 0; dq_out <= 0;
        end else begin
            if (!refresh || (grant && due)) timer <= 0;
            else if (!due) timer <= timer+1'b1;
            if (fetch && !enqueue) overflow <= 1;
            if (enqueue) begin
                queue[tail] <= fetch_addr;
                tail <= tail + 1'b1;
            end
            if (dequeue) head <= head + 1'b1;
            case ({enqueue,dequeue})
                2'b10: used <= used + 1'b1;
                2'b01: used <= used - 1'b1;
                default: ;
            endcase
            case (phase)
                IDLE: if (grant) begin
                    refreshing <= due;
                    display <= dequeue;
                    fetched_addr <= due ? {refresh_row,9'b0} : dequeue ? queue[head] : addr;
                    if (due) refresh_row <= refresh_row + 1'b1;
                    mask <= due || dequeue ? 0 : lanes;
                    dq_out <= wdata;
                    phase <= ROW;
                end
                ROW: phase <= COLUMN;
                COLUMN: phase <= ACCESS;
                ACCESS: phase <= SAMPLE;
                SAMPLE: phase <= PRECHARGE;
                default: phase <= IDLE;
            endcase
        end
    end
    logic selected, data_phase;
    assign selected = rst_n && phase >= ROW && phase <= SAMPLE;
    assign data_phase = selected && !refreshing && phase >= ACCESS;
    assign ma = phase == IDLE ? (due ? refresh_row : used != 0 ? queue[head][17:9] : addr[17:9])
              : phase == ROW ? fetched_addr[17:9] : fetched_addr[8:0];
    assign ras_n = !selected;
    assign cas_n = data_phase ? (|mask ? ~mask : 8'b0) : '1;
    assign we_n = !(selected && phase >= COLUMN && |mask);
    assign oe_n = !(data_phase && !(|mask));
    assign dq_oe = !we_n;
    assign ready = data_phase && phase == SAMPLE && !display;
    assign fetched = data_phase && phase == SAMPLE && display;
`ifdef FORMAL
    `include "sst1_edo_props.sv"
`endif
endmodule
