#!/bin/sh
# Mutation check: each mutant applies one plausible RTL defect to a copy of
# src/ and the simulation gate (directed traces only) must reject it.
# Runs inside hevangel/ai-hw-engineer.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
MUT=$WORK/mutation
rm -rf "$MUT"
mkdir -p "$MUT"

# name|file|sed expression
cat > "$MUT/mutants.txt" <<'LIST'
plane_pair_order|ati_gs_pixel.sv|s/pix = {b_pair\[0\], a_pair\[1\], a_pair\[0\], b_pair\[1\]}/pix = {b_pair[1], a_pair[1], a_pair[0], b_pair[0]}/
ninth_column_range|ati_gs_pixel.sv|s/(b0\[7:5\] == 3'b110)/(b0[7:5] == 3'b101)/
cga_window_mirror|ati_graphics_solution.sv|s/vram_cpu_addr = {2'b10, mem_addr\[13:0\]}/vram_cpu_addr = {1'b1, mem_addr[14:0]}/
emulation_bank|ati_graphics_solution.sv|s/ra\[2:1\] : ra\[1:0\]/ra[1:0] : ra[1:0]/
vsync_length|ati_gs_crtc.sv|s/vs_count == 4'd15/vs_count == 4'd14/
cursor_board_blink|ati_graphics_solution.sv|s/s_cursor <= c_cursor \&\& blink\[3\]/s_cursor <= c_cursor/
palette_set|ati_gs_defs.svh|s/(sel\[5\] ? 3'd5 : 3'd4)/(sel[5] ? 3'd4 : 3'd5)/
text_blink_enable|ati_gs_pixel.sv|s/(color_mode\[5\] \&\& b1\[7\] \&\& char_blink)/(b1[7] \&\& char_blink)/
underline_row|ati_gs_pixel.sv|s/(ra == 5'd12)/(ra == 5'd13)/
text40_doubling|ati_gs_pixel.sv|s/p\[3:1\] : p\[2:0\];/p[2:0] : p[2:0];/
plane_swap|ati_graphics_solution.sv|s/mem_addr\[14\] ^ ext_mode\[6\]/mem_addr[14]/
variant_a_plantronics|ati_graphics_solution.sv|s/(VARIANT == 0) ? (bus_din \& 8'h8F) : bus_din/bus_din/
variant_plus_no_plantronics|ati_graphics_solution.sv|s/(VARIANT == 0) ? (bus_din \& 8'h8F)/(VARIANT >= 0) ? (bus_din \& 8'h8F)/
crtc_row_advance|ati_gs_crtc.sv|s/row_start <= row_start + {6'd0, r1_hdisp};/row_start <= row_start + {6'd0, r1_hdisp} + 14'd1;/
LIST

killed=0; total=0
while IFS='|' read -r name file expr; do
    total=$((total + 1))
    dir=$MUT/$name
    cp -r "$ROOT/src" "$dir"
    sed -i "$expr" "$dir/$file"
    if cmp -s "$ROOT/src/$file" "$dir/$file"; then
        echo "ERROR: mutant $name did not change $file"; exit 1
    fi
    if GS_SRC=$dir GS_WORK_DIR=$MUT/work_$name sh "$ROOT/scripts/run_sim.sh" 0 > "$dir.log" 2>&1; then
        echo "SURVIVED: $name"
    else
        echo "killed:   $name"; killed=$((killed + 1))
    fi
done < "$MUT/mutants.txt"
echo "mutation score: $killed/$total"
[ "$killed" -eq "$total" ]
