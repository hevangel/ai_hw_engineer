// Pins of p5_cpu that most benches leave inactive, and its trace outputs.
// IGNNE# is active: the replay reference reports x87 errors outside CR0.NE
// as the PC/AT does and continues.
/* verilator lint_off UNUSEDSIGNAL */
logic nmi = 0, smi_n = 1, init = 0, flush_n = 1, a20m_n = 1, ignne_n = 0;
logic smiact_n, ferr_n, shutdown;
logic [7:0] dp_out, dp_in = 0;
logic dp_valid = 0, ap_in = 0, pen_n = 1, buschk_n = 1;
logic pchk_n, ap_out, apchk_n, iu, iv, ibt;
logic [3:0] bt;
logic [1:0] pm;
logic apicen = 1, apic_tx_valid, apic_tx_ready = 1, apic_rr_valid = 0, apic_rx_valid = 0;
logic [3:0] apic_id = 2;
logic [1:0] apic_tx_status = 0;
logic [31:0] apic_rr_data = 0, apic_rx_rdata;
p5_pkg::apic_msg_t apic_tx_msg, apic_rx_msg = '0;
logic apic_rx_hit, apic_rx_retry, apic_rx_focus;
logic [7:0] apic_apr;
// Driven by p5_snooper.svh
logic snoop_on = 0, hold, ahold, eads_n, inv, shared;
logic [31:5] a_in;
int n_snoop, n_hit, n_mod;
/* verilator lint_on UNUSEDSIGNAL */
