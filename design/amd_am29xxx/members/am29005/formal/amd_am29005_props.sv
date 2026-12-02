// Top-level formal property for AMD Am29005 (Pub 09075 Rev. E):
// MPGM[1:0] are always driven Low (2'b00).
always @(*) begin
  assert(mpgm_o == 2'b00);
end
