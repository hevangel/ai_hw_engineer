// 82378IB encoded chip selects (data book 5.5.2.4 and table 5-28):
// ECSADDR[2:0] and ECSEN# feed two external 74F138 decoders that select the
// utility bus devices. ECSEN# low is the first decoder, high the second.
// The address decodes come in already qualified by their command.
`default_nettype none
module sio_ecs (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic       sysclk,
    input  wire logic       cs_rtc,       // 70h-77h
    input  wire logic       a0,           // SA0 of that access
    input  wire logic       io_write,
    input  wire logic       cs_kbc, bios_cs, cs_fdc, cs_ide, cs_ide_alt,
    input  wire logic       cs_cfg_page, cs_cfg_ram, cs_com_a, cs_com_b, cs_lpt,
    output logic [2:0]      ecs_addr,
    output logic            ecs_en_n
);
    // RTCALE# starts as IOW# falls and lasts two SYSCLKs.
    logic       rtc_index, sysclk_q;
    logic [1:0] edges;
    assign rtc_index = cs_rtc && !a0 && io_write;

    always_ff @(posedge clk) begin
        sysclk_q <= sysclk;
        if (!rst_n || !rtc_index) edges <= 2'd0;
        else if (sysclk && !sysclk_q && edges != 2'd2) edges <= edges + 2'd1;
    end

    always_comb begin
        {ecs_addr, ecs_en_n} = 4'b1111;                  // idle
        if (rtc_index && edges != 2'd2) {ecs_addr, ecs_en_n} = 4'b0000;
        else if (cs_rtc && a0)          {ecs_addr, ecs_en_n} = 4'b0010;
        else if (cs_kbc)                {ecs_addr, ecs_en_n} = 4'b0100;
        else if (bios_cs)               {ecs_addr, ecs_en_n} = 4'b0110;
        else if (cs_ide_alt)            {ecs_addr, ecs_en_n} = 4'b1100;
        else if (cs_fdc)                {ecs_addr, ecs_en_n} = 4'b1000;
        else if (cs_ide)                {ecs_addr, ecs_en_n} = 4'b1010;
        else if (cs_cfg_page)           {ecs_addr, ecs_en_n} = 4'b0011;
        else if (cs_cfg_ram)            {ecs_addr, ecs_en_n} = 4'b0101;
        else if (cs_com_a)              {ecs_addr, ecs_en_n} = 4'b0111;
        else if (cs_com_b)              {ecs_addr, ecs_en_n} = 4'b1001;
        else if (cs_lpt)                {ecs_addr, ecs_en_n} = 4'b1011;
    end
endmodule
`default_nettype wire
