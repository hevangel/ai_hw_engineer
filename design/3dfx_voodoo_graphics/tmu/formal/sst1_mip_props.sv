`ifdef FORMAL
module sst1_mip_props;
    (* anyconst *) logic [3:0] level;
    (* anyconst *) logic [7:0] u, v;
    (* anyconst *) logic wide, split, odd, two_bytes;
    (* anyconst *) logic [1:0] aspect;
    (* anyconst *) logic [17:0] base;
    logic [20:0] address;
    logic [7:0] xmask, ymask;
    sst1_mip dut (.*);
    always_comb begin
        assume(level <= 8);
        assert((xmask & (xmask+1'b1)) == 0);
        assert((ymask & (ymask+1'b1)) == 0);
        if (wide) assert(xmask == (8'hff >> level));
        else assert(ymask == (8'hff >> level));
        if (level == 8) assert(xmask == 0 && ymask == 0);
        if (two_bytes) assert(!address[0]);
        if (level == 0 && u == 0 && v == 0) assert(address == {base,3'b0});
        if (level == 1 && u == 0 && v == 0 && split && odd)
            assert(address == {base,3'b0});
        cover(base == '1 && level == 1 && !split && u == 0 && v == 0 && address < 131072);
    end
endmodule
`endif
