// Start of the bus, disconnection and reconnection: CONNECT, CLKFWDRST and PROCRDY (specification 5.6).
//
// The states and the numbers in the comments are those of DS figure 7 and NB table 7.
module k7_conn
(
    input  logic        clk, rst_n,
    input  logic        sysclk, connect, clkfwdrst,
    output logic        procrdy,
    output logic        tick,                   // a transfer goes out in this clock
    output logic        clear,                  // no clocks arrive
    output logic        on,                     // state Connect: commands may be sent
    output logic        slow,                   // the core clock may slow down
    input  logic        wake,                   // an event that ends Halt and Stop Grant; also a request for the bus
    input  logic        idle,                   // all is answered
    output logic        say,                    // send a Connect special cycle
    output logic [26:0] sip
);
    // The three signals belong to SYSCLK, which the core clock is made from. So it can look at them a little later
    logic c_s, f_s, ready;
    always_ff @(posedge sysclk) {c_s, f_s, procrdy} <= {connect, clkfwdrst, ready};
    logic [1:0] s;
    logic       edge_, rise;
    always_ff @(posedge clk) s <= {s[0], sysclk};
    assign edge_ = s[0] != s[1];
    assign rise  = s == 2'b01;

    typedef enum logic [3:0] {
        S_RESET, S_DROP, S_AGAIN, S_START, S_SIP, S_READY,                              // start
        S_CONNECT, S_DIS_PEND, S_DIS, S_CON_1, S_CON_2                                  // figure 7
    } st_t;
    st_t        st;
    logic [4:0] n;
    logic       first, woken;                   // first: after RESET#
    logic       armed;                          // CONNECT has been high since the last disconnection or its end
    logic       go;
    assign go    = st == S_CON_2 && rise && n == 5'd2;                                  // 6: the clocks start
    assign tick  = edge_ && (go || st inside {S_CONNECT, S_DIS_PEND} || (st == S_DIS && !f_s));
    assign on    = st == S_CONNECT;
    assign ready = !(st inside {S_DROP, S_AGAIN, S_START, S_SIP, S_DIS});
    assign slow  = st == S_DIS;
    always_ff @(posedge clk) begin
        say   <= 1'b0;
        clear <= f_s;
        if (st inside {S_DIS_PEND, S_DIS, S_CON_1, S_CON_2} && wake) woken <= 1'b1;
        unique case (st)
            S_RESET: st <= S_DROP;                                                      // NB 2
            S_DROP:  if (rise && !f_s) st <= S_AGAIN;                                   // NB 3
            S_AGAIN: if (rise && f_s) begin st <= c_s ? S_SIP : S_START; n <= '0; end   // NB 4. The start bit may come with it
            S_START: if (rise && c_s) begin st <= S_SIP; n <= '0; end                   // NB 5
            S_SIP:   if (rise) begin
                sip <= {c_s, sip[26:1]};        // the first bit ends in place 0
                n   <= n + 5'd1;
                if (n == 5'd26) st <= S_READY;
            end
            S_READY: if (rise) st <= S_CON_1;                                           // NB 6
            S_CONNECT: if (rise && c_s) armed <= 1'b1;
                else if (rise && armed) begin st <= S_DIS_PEND; woken <= 1'b0; armed <= 1'b0; end     // 1
            S_DIS_PEND:
                if (wake || woken) begin st <= S_CONNECT; say <= 1'b1; woken <= 1'b0; end       // 2, B
                else if (idle) st <= S_DIS;                                             // 3
            S_DIS:   if (f_s && (wake || woken || (rise && c_s))) st <= S_CON_1;        // 4, C. A, CLKFWDRST, is the system's
            S_CON_1: if (rise && !f_s) begin st <= S_CON_2; n <= '0; end                // 5
            S_CON_2: if (rise) begin
                n <= n + 5'd1;
                if (n == 5'd2) begin
                    st    <= S_CONNECT;
                    first <= 1'b0;
                    say   <= !first && (woken || wake);                                 // ASSUMPTION A59
                    woken <= 1'b0;
                end
            end
            default: st <= S_RESET;
        endcase
        if (!rst_n) begin st <= S_RESET; first <= 1'b1; armed <= 1'b0; woken <= 1'b0; clear <= 1'b1; n <= '0; sip <= '0; end
    end
endmodule
