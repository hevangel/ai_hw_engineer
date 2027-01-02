// The encoded chip selects (table 5-28) for any decodes.
module sio_ecs_props (input logic clk);
    (* anyseq *) logic sysclk, cs_rtc, a0, io_write, cs_kbc, bios_cs, cs_fdc,
                       cs_ide, cs_ide_alt, cs_cfg_page, cs_cfg_ram, cs_com_a,
                       cs_com_b, cs_lpt;
    logic       rst_n = 1'b0;
    logic [2:0] ecs_addr;
    logic       ecs_en_n;
    sio_ecs dut (.*);
    logic none;
    assign none = !(cs_rtc || cs_kbc || bios_cs || cs_fdc || cs_ide
                    || cs_ide_alt || cs_cfg_page || cs_cfg_ram || cs_com_a
                    || cs_com_b || cs_lpt);
    always @(posedge clk) begin
        rst_n <= 1'b1;
        if (none) assert ({ecs_addr, ecs_en_n} == 4'b1111);
        // RTCALE# belongs to writes of the index port only
        if ({ecs_addr, ecs_en_n} == 4'b0000) assert (cs_rtc && !a0 && io_write);
        if ({ecs_addr, ecs_en_n} == 4'b0110) assert (bios_cs);
        cover (rst_n && {ecs_addr, ecs_en_n} == 4'b0000);
        cover (rst_n && {ecs_addr, ecs_en_n} == 4'b1011);
        cover (rst_n && cs_rtc && !a0 && io_write && ecs_en_n);
    end
endmodule
