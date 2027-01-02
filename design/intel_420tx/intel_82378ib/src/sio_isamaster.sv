// The 82378IB as an ISA slave to an ISA bus master (data book 5.3.3-5.3.5):
// master memory cycles forwarded to PCI through the line buffer, master
// access to the SIO's registers, and byte swapping between a 16-bit master
// and an 8-bit ISA slave. The master owns the bus through a cascade channel
// and MASTER#. Commands are taken as synchronous to PCICLK.
`default_nettype none
module sio_isamaster (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        active,       // MASTER# with the bus granted

    input  wire logic [23:0] sa,
    input  wire logic        sbhe_n,
    input  wire logic        memr_n, memw_n, ior_n, iow_n,
    input  wire logic [15:0] sd_i,
    input  wire logic        memcs16_n, iocs16_n,   // from the ISA slave

    input  wire logic        to_pci,       // decode of sa
    input  wire logic        at_claim,     // a register of the AT block
    input  wire logic        at_snoop,
    input  wire logic [7:0]  at_rdata,

    output logic             iochrdy_o,    // 0 extends the cycle
    output logic             memcs16_o_n,
    output logic             smemr_n, smemw_n,
    output logic [15:0]      sd_o,
    output logic [1:0]       sd_oe,

    // register access
    output logic             at_strobe,
    output logic             at_we,
    output logic [7:0]       at_wdata,

    // line buffer
    output logic             m_req,
    output logic             m_we,
    output logic [31:0]      m_addr,
    output logic [3:0]       m_be,
    output logic [31:0]      m_wdata,
    input  wire logic        m_done,
    input  wire logic [31:0] m_rdata
);
    logic mem, io, memory_cycle, register_cycle, odd_byte;
    assign mem = active && (!memr_n || !memw_n);
    assign io  = active && (!ior_n || !iow_n);
    assign memory_cycle   = mem && to_pci;
    assign register_cycle = io && (at_claim || at_snoop);
    // a 16-bit master putting one byte on SD15-8
    assign odd_byte = sa[0] && !sbhe_n;

    logic        done;                     // this command has been served
    logic [15:0] held;
    assign m_req   = memory_cycle && !done;
    assign m_we    = !memw_n;
    assign m_addr  = {8'h00, sa[23:2], 2'b00};
    logic [1:0] half;                      // byte enables within the word
    assign half    = sa[0] ? 2'b10 : {!sbhe_n, 1'b1};
    assign m_be    = sa[1] ? {half, 2'b00} : {2'b00, half};
    logic [15:0] word;                     // data by address lane
    assign word    = !sa[0] ? sd_i
                     : {2{sbhe_n ? sd_i[7:0] : sd_i[15:8]}};
    assign m_wdata = {word, word};

    assign at_strobe = register_cycle && !done;
    assign at_we     = !iow_n;
    assign at_wdata  = odd_byte ? sd_i[15:8] : sd_i[7:0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            done <= 1'b0; held <= 16'h0;
        end else if (!mem && !io)
            done <= 1'b0;
        else if (m_req && m_done) begin
            done <= 1'b1;
            held <= sa[1] ? m_rdata[31:16] : m_rdata[15:0];
        end else if (at_strobe) begin
            done <= 1'b1;
            held <= {2{at_rdata}};
        end
    end

    // PCI cycles run as 16-bit extended cycles, registers as 8-bit ones.
    assign iochrdy_o   = !((memory_cycle || register_cycle) && !done);
    assign memcs16_o_n = !(active && to_pci);
    assign smemr_n = !(active && !memr_n && sa[23:20] == 4'h0);
    assign smemw_n = !(active && !memw_n && sa[23:20] == 4'h0);

    logic reading, slave16, swap;
    assign reading = memory_cycle && !memr_n
                     || register_cycle && at_claim && !ior_n;
    assign slave16 = mem ? !memcs16_n : !iocs16_n;
    assign swap    = (mem && !to_pci || io && !register_cycle) && odd_byte
                     && !slave16;

    always_comb begin
        sd_o = 16'h0;
        sd_oe = 2'b00;
        if (reading && done) begin
            if (register_cycle) begin
                sd_o = held;
                sd_oe = odd_byte ? 2'b10 : 2'b01;
            end else if (sa[0] && sbhe_n) begin       // 8-bit master
                sd_o = {2{held[15:8]}};
                sd_oe = 2'b01;
            end else begin
                sd_o = held;
                sd_oe = {!sbhe_n, !sa[0]};
            end
        end else if (swap) begin
            // master writes go down to the slave, reads come up to the master
            if (!memw_n || !iow_n) begin
                sd_o = {2{sd_i[15:8]}};
                sd_oe = 2'b01;
            end else begin
                sd_o = {2{sd_i[7:0]}};
                sd_oe = 2'b10;
            end
        end
    end
endmodule
`default_nettype wire
