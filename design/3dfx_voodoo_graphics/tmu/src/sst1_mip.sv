// Byte address of a texel in the 2 MiB bank. Base registers use eight
// byte units. Every stored mip consumes at least four texels.
module sst1_mip (
    input logic [3:0] level,
    input logic [7:0] u, v,
    input logic wide, split, odd, two_bytes,
    input logic [1:0] aspect,
    input logic [17:0] base,
    output logic [20:0] address,
    output logic [7:0] xmask, ymask
);
    logic [3:0] xlog, ylog, pitch;
    logic [20:0] offset, index;
    always_comb begin
        xlog = wide ? 8 : 8 - 4'(aspect);
        ylog = wide ? 8 - 4'(aspect) : 8;
        pitch = xlog > level ? xlog - level : 0;
        xmask = 8'hff >> (8 - pitch);
        ymask = 8'hff >> (8 - (ylog > level ? ylog - level : 0));
        offset = 0;
        for (int n = 0; n < 8; n++) begin
            if (n < level && (!split || odd == n[0])) begin
                // Width or height may already be 1. The wider side starts at 256.
                offset = offset + (21'd1 << ((n == 7) ? 2 :
                         8-n + ((8-n > int'(aspect)) ? 8-n-int'(aspect) : 0)));
            end
        end
        index = offset + (21'(v) << pitch) + 21'(u);
        address = {base,3'b0} + (index << two_bytes);
    end
endmodule
