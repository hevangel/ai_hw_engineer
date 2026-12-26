// Integer divider, one quotient bit per clock. It works beside the other
// units: port 0 takes new micro-ops meanwhile. A DIV instruction of 8, 16 or
// 32 bits has latency 19, 23 or 39 (FOG tables). Two of these clocks belong
// to the micro-ops that join the dividend and pick the result.
module p6_div (
    input  logic        clk, rst_n,
    input  logic        go, sgn, kill,
    input  logic [1:0]  sz,
    input  logic [63:0] a,                       // dividend of twice the size
    input  logic [31:0] b,
    output logic        busy, done,              // done stays until taken
    input  logic        take,
    output logic [63:0] q,                       // {remainder, quotient}
    output logic        fault
);
    logic [5:0]  n, cnt;
    logic [1:0]  s;
    logic        nq, nr, ovf, sg;
    logic [63:0] aa;
    logic [31:0] ba, dv;
    logic [32:0] rem;
    logic [31:0] quo;
    logic [33:0] dif;
    logic        an, bn;
    always_comb begin
        an = sgn && (sz == 0 ? a[15] : sz == 1 ? a[31] : a[63]);
        bn = sgn && (sz == 0 ? b[7] : sz == 1 ? b[15] : b[31]);
        aa = sz == 0 ? {48'b0, a[15:0]} : sz == 1 ? {32'b0, a[31:0]} : a;
        ba = sz == 0 ? {24'b0, b[7:0]} : sz == 1 ? {16'b0, b[15:0]} : b;
        if (an) aa = (~aa + 64'd1) & (sz == 0 ? 64'hffff : sz == 1 ? 64'hffffffff : 64'hffffffffffffffff);
        if (bn) ba = (~ba + 32'd1) & (sz == 0 ? 32'hff : sz == 1 ? 32'hffff : 32'hffffffff);
        n = sz == 0 ? 6'd8 : sz == 1 ? 6'd16 : 6'd32;
        dif = {rem, quo[31]} - {2'b0, dv};
    end
    logic [31:0] qs, rs, qm;
    logic        sq;
    always_comb begin
        qm = s == 0 ? 32'hff : s == 1 ? 32'hffff : 32'hffffffff;
        sq = s == 0 ? quo[7] : s == 1 ? quo[15] : quo[31];
        qs = (nq ? ~quo + 32'd1 : quo) & qm;
        rs = (nr ? ~rem[31:0] + 32'd1 : rem[31:0]) & qm;
        q = s == 0 ? {48'b0, rs[7:0], qs[7:0]} : s == 1 ? {32'b0, rs[15:0], qs[15:0]} : {rs, qs};
        // The quotient does not fit: also a signed one whose magnitude is too large
        fault = ovf || (sg && sq && !(nq && (quo & (qm >> 1)) == 0));
    end
    assign done = busy && cnt == 0;
    logic [5:0] extra;                           // sign handling and rounding up to Intel's latency
    always_ff @(posedge clk) begin
        if (go) begin
            busy <= 1; s <= sz; sg <= sgn; nq <= an ^ bn; nr <= an; dv <= ba;
            rem <= {1'b0, sz == 0 ? {24'b0, aa[15:8]} : sz == 1 ? {16'b0, aa[31:16]} : aa[63:32]};
            quo <= sz == 0 ? {aa[7:0], 24'b0} : sz == 1 ? {aa[15:0], 16'b0} : aa[31:0];
            ovf <= (sz == 0 ? {24'b0, aa[15:8]} : sz == 1 ? {16'b0, aa[31:16]} : aa[63:32]) >= ba;
            cnt <= n; extra <= sz == 0 ? 6'd7 : 6'd3;
        end else if (busy) begin
            if (extra != 0) extra <= extra - 6'd1;
            else if (cnt != 0) begin
                cnt <= cnt - 6'd1;
                rem <= dif[33] ? {rem[31:0], quo[31]} : dif[32:0];
                quo <= {quo[30:0], !dif[33]};
            end
            if (done && take) busy <= 0;
        end
        if (kill) busy <= 0;
        if (!rst_n) begin busy <= 0; cnt <= 0; extra <= 0; end
    end
endmodule
