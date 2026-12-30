// The ISA-slave side: the SIO drives nothing and holds nothing off when no
// master owns the bus, and a forwarded cycle ends only once it was served.
module sio_isamaster_props (input logic clk);
    (* anyseq *) logic        active, sbhe_n, memr_n, memw_n, ior_n, iow_n;
    (* anyseq *) logic        memcs16_n, iocs16_n, to_pci, at_claim, at_snoop;
    (* anyseq *) logic        m_done;
    (* anyseq *) logic [23:0] sa;
    (* anyseq *) logic [15:0] sd_i;
    (* anyseq *) logic [7:0]  at_rdata;
    (* anyseq *) logic [31:0] m_rdata;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        iochrdy_o, memcs16_o_n, smemr_n, smemw_n, at_strobe, at_we;
    logic        m_req, m_we;
    logic [15:0] sd_o;
    logic [1:0]  sd_oe;
    logic [7:0]  at_wdata;
    logic [31:0] m_addr, m_wdata;
    logic [3:0]  m_be;

    sio_isamaster dut (.*);

    logic cmd;
    assign cmd = !(memr_n && memw_n && ior_n && iow_n);
    logic served = 1'b0;                   // since the command began

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // one command at a time, address and decode stable under it
        assume ({!memr_n, !memw_n, !ior_n, !iow_n} == 4'h0
                || $onehot({!memr_n, !memw_n, !ior_n, !iow_n}));
        if (past && cmd && $past(cmd))
            assume ($stable({active, sa, sbhe_n, sd_i, memr_n, memw_n, ior_n,
                             iow_n, to_pci, at_claim, at_snoop}));
        if (m_done) assume (past && $past(m_req));
        if (!rst_n || !cmd) served <= 1'b0;
        else if (m_req && m_done || at_strobe) served <= 1'b1;
        if (rst_n) begin
            if (!active) assert (iochrdy_o && memcs16_o_n && sd_oe == 2'b00
                                 && !m_req && !at_strobe);
            if (active && cmd && (to_pci && !(memr_n && memw_n))
                && iochrdy_o) assert (served);
            assert (!(at_strobe && served));   // one register access a cycle
            if (m_req) assert (m_be != 4'h0);
        end
        cover (past && served && m_we);
        cover (past && served && !memr_n && sd_oe == 2'b11);
        cover (past && at_strobe && !ior_n);
    end
endmodule
