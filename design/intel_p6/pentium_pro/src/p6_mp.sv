// V3 7.5.6. The external APIC agent arbitrates round-robin and
// broadcasts each granted command to the other packages. tx_ready
// supplies the sender's own copy, so the agent must not echo it.
module p6_mp import p6_pkg::*; (
    input  logic clk, rst_n, elect, application_processor, mp_error,
    input  logic [3:0] apic_id,
    output logic bsp, active, mp_shutdown,
    output logic tx_valid, rx_hit,
    output apic_msg_t tx_msg,
    input  logic tx_ready, rx_valid,
    input  logic [1:0] tx_status,
    input  apic_msg_t rx_msg
);
    typedef enum logic [2:0] {FIRST, LOST, FINAL, WATCH, DONE, FAILED} phase_t;
    phase_t phase;
    logic [3:0] id, winner;
    logic [15:0] seen;
    logic sent, bipi, fipi;
    assign active = phase != DONE;
    assign mp_shutdown = phase == FAILED;
    assign tx_valid = rst_n && phase inside {FIRST, LOST, FINAL};
    assign sent = tx_valid && tx_ready;
    always_comb begin
        tx_msg = '0;
        tx_msg.dest = 8'h0f;
        tx_msg.vector = {phase == FINAL ? 4'h1 : 4'h4, id};
    end
    // All boot messages use fixed delivery to all, including self.
    // Ordinary interrupts are disabled during the election.
    assign bipi = rx_msg.vector[7:4] == 4 && !seen[rx_msg.vector[3:0]];
    assign fipi = phase == WATCH && rx_msg.vector == {4'h1, winner};
    assign rx_hit = rx_valid && active && !mp_shutdown && !rx_msg.eoi &&
                    !rx_msg.logical && rx_msg.mode == 0 && !rx_msg.trig &&
                    !rx_msg.level && rx_msg.dest == 8'h0f &&
                    rx_msg.vector[3:0] != 15 && (bipi || fipi);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            id <= apic_id;
            phase <= !elect ? DONE : apic_id == 15 ? FAILED : FIRST;
            seen <= 16'b1 << apic_id;
            winner <= 0;
            bsp <= !elect && !application_processor;
        end else if (active && !mp_shutdown) begin
            // The agent reports checksum or acceptance failure to all
            // participants. No agent may release its core on that clock.
            if (mp_error || (sent && (tx_status != 0 || rx_valid)) ||
                (rx_valid && !rx_hit)) phase <= FAILED;
            else if (sent) begin
                case (phase)
                    FIRST: begin phase <= FINAL; bsp <= 1; end
                    LOST:  phase <= WATCH;
                    FINAL: phase <= DONE;
                    default: ;
                endcase
            end else if (rx_hit) begin
                if (fipi) phase <= DONE;
                else begin
                    seen[rx_msg.vector[3:0]] <= 1;
                    if (phase == FIRST) begin
                        winner <= rx_msg.vector[3:0];
                        phase <= LOST;
                    end
                end
            end
        end
    end
endmodule
