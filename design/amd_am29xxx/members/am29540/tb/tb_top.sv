`default_nettype none

module tb_top (
    input  wire        cp_i,
    input  wire        i1_i,
    input  wire        i0_i,
    input  wire [3:0]  tl_i,
    input  wire        tsel_n_i,
    input  wire        tstrb_n_i,
    input  wire        radix4_n2_i,
    input  wire        psd_n_i,
    input  wire        dit_ndif_i,
    input  wire        sel_n_i,
    input  wire        strb_n_i,
    input  wire [3:0]  as_i,
    input  wire        oe_i,
    input  wire [15:0] a_i,
    output wire [15:0] a_o,
    output wire        a_oe_o,
    output wire        it_comp_o,
    output wire        fft_comp_o,
    output wire        even_odd_o
);

    amd_am29540 dut (
        .cp_i(cp_i),
        .i1_i(i1_i),
        .i0_i(i0_i),
        .tl_i(tl_i),
        .tsel_n_i(tsel_n_i),
        .tstrb_n_i(tstrb_n_i),
        .radix4_n2_i(radix4_n2_i),
        .psd_n_i(psd_n_i),
        .dit_ndif_i(dit_ndif_i),
        .sel_n_i(sel_n_i),
        .strb_n_i(strb_n_i),
        .as_i(as_i),
        .oe_i(oe_i),
        .a_i(a_i),
        .a_o(a_o),
        .a_oe_o(a_oe_o),
        .it_comp_o(it_comp_o),
        .fft_comp_o(fft_comp_o),
        .even_odd_o(even_odd_o)
    );

endmodule

`default_nettype wire
