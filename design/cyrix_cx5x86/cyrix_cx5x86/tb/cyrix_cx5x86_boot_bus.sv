// Connect the 5x86 to the historical PC fixtures. Its configuration starts as a
// BIOS would leave it: prediction on and, with WRITE_BACK, CCR2.USE_WBAK with
// LOCK_NW so the operating system keeps the reset value CR0.NW = 1.
module cyrix_cx5x86_boot_bus #(
    parameter bit WRITE_BACK = 1'b1
) (
    input  logic          clk, rst_n, a20m_n, intr,
    input  logic [31:0]   mem_rdata,
    output logic          mem_valid, mem_write, mem_io, mem_fetch, mem_inta,
    output logic [31:2]   mem_addr,
    output logic [3:0]    mem_be,
    output logic [31:0]   mem_wdata, io_ip,
    output logic          retire, halted, unsupported,
    output logic [1791:0] debug_state
);
    logic physical_valid, physical_write;
    logic [31:2] physical_addr;
    logic [3:0] physical_be;
    logic [31:0] physical_wdata;
    logic io_valid, io_write, io_ready, irq_request, port_selected;
    logic [15:0] io_port;
    logic [15:2] port_word;
    logic [2:0] io_size;
    logic [31:0] io_wdata, io_rdata, io_first_word;
    logic [31:0] eip, eflags, cr0;
    logic [15:0] cs;
    logic [255:0] registers;
    logic io_follow;
    logic [7:0] io_lanes;
    logic [63:0] io_words;

    /* verilator lint_off PINCONNECTEMPTY */
    cyrix_cx5x86 #(.PCR0_RESET(`ifdef CX_PCR0 `CX_PCR0 `else 8'h07 `endif), .CCR2_RESET(WRITE_BACK ? 8'h06 : 8'h00)) cpu (
        .clk, .rst_n, .clkmul(1'b0), .flush_n(1'b1), .snoop_valid(1'b0), .snoop_addr('0),
        .snoop_invalidate(1'b0), .snoop_done(), .hitm(), .mem_copy_back(), .mem_lock(),
        .mem_valid(physical_valid), .mem_addr(physical_addr), .mem_be(physical_be),
        .mem_write(physical_write), .mem_wdata(physical_wdata), .mem_ready(physical_valid),
        // The 640K to 1M device window is not cacheable.
        .mem_rdata, .mem_cacheable(!(physical_addr[31:20] == 0 && physical_addr[19:16] >= 4'ha)),
        .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(),
        .io_valid, .io_port, .io_size, .io_write, .io_wdata, .io_ready, .io_rdata,
        .intr, .irq_request, .irq_ready(mem_inta), .irq_vector(mem_rdata[7:0]), .ferr_n(), .ignne_n(1'b1),
        .retire, .retire_ip(), .halted, .unsupported, .agi_stall(), .branch_events(),
        .eip, .eflags, .cr0, .cs, .registers
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign mem_inta = !physical_valid && irq_request;
    assign port_selected = !physical_valid && !irq_request && io_valid;
    assign mem_valid = physical_valid || mem_inta || port_selected;
    assign mem_io = mem_inta || port_selected;
    assign mem_fetch = physical_valid && !cpu.l1.owner;
    assign mem_write = !mem_inta && (port_selected ? io_write : physical_write);
    assign io_ip = cpu.pipeline.ex.ip;
    assign port_word = io_port[15:2] + 14'(io_follow);
    assign mem_addr = mem_inta ? '0 : port_selected ? {16'b0, port_word} :
                      {physical_addr[31:21], physical_addr[20] && a20m_n, physical_addr[19:2]};
    assign io_lanes = ((8'd1 << io_size) - 8'd1) << io_port[1:0];
    assign io_words = {32'b0, io_wdata} << {io_port[1:0], 3'b0};
    assign mem_be = mem_inta ? 4'b0001 : port_selected ? (io_follow ? io_lanes[7:4] : io_lanes[3:0]) : physical_be;
    assign mem_wdata = mem_inta ? '0 : port_selected ? (io_follow ? io_words[63:32] : io_words[31:0]) : physical_wdata;
    assign io_ready = port_selected && (!(|io_lanes[7:4]) || io_follow);
    assign io_rdata = 32'((io_follow ? {mem_rdata, io_first_word} : {32'b0, mem_rdata}) >>
                         {io_port[1:0], 3'b0});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_follow <= 0;
            io_first_word <= 0;
        end else if (port_selected) begin
            io_follow <= !io_follow && |io_lanes[7:4];
            io_first_word <= mem_rdata;
        end
    end

    always_comb begin
        debug_state = '0;
        debug_state[255:0] = registers;
        debug_state[8*32 +: 32] = eip;
        debug_state[9*32 +: 32] = eflags;
        for (int seg = 0; seg < 6; seg++) begin
            debug_state[(10+seg)*32 +: 16] = seg == 1 ? cs : cpu.pipeline.segment_selector[seg];
            debug_state[(16+seg)*32 +: 32] = seg == 1 ? cpu.pipeline.cs_base : cpu.pipeline.segment_base[seg];
        end
        debug_state[34*32 +: 32] = cr0;
        debug_state[35*32 +: 32] = cpu.pipeline.cr2;
        debug_state[36*32 +: 32] = cpu.pipeline.cr3;
        debug_state[39*32 +: 32] = cpu.pipeline.idtr_base;
        debug_state[40*32 +: 16] = cpu.pipeline.idtr_limit;
    end
endmodule
