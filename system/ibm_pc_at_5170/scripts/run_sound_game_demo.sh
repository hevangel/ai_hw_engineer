#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SYS_DIR=$(dirname "$SCRIPT_DIR")
REPO_DIR=$(CDPATH= cd -- "$SYS_DIR/../.." && pwd)
WORK_DIR="$SYS_DIR/work/sound_game_demo"
mkdir -p "$WORK_DIR"

. "$SCRIPT_DIR/sources.sh"
SB_SRCS="$REPO_DIR/design/yamaha_ym3812/src/ym3812_tables_pkg.sv \
 $REPO_DIR/design/yamaha_ym3812/src/ym3812_dac_enc.sv \
 $REPO_DIR/design/yamaha_ym3812/src/yamaha_ym3812.sv \
 $REPO_DIR/design/yamaha_ymf262/src/yamaha_ymf262.sv \
 $REPO_DIR/design/philips_saa1099/src/philips_saa1099.sv \
 $REPO_DIR/design/sound_blaster/src/sb_dsp.sv \
 $REPO_DIR/design/sound_blaster/src/sb_mixer.sv \
 $REPO_DIR/design/sound_blaster/src/sound_blaster.sv"

echo "=== 1. Lint full IBM PC AT 5170 + VGA + Sound Blaster 16 top ==="
# shellcheck disable=SC2086
verilator --lint-only -Wall -Wno-SYNCASYNCNET --timescale-override 1ns/1ps \
    --top-module ibm_pc_at_5170_vga_sb \
    $BOARD_RTL $CHANNEL_RTL $VGA_RTL $SB_SRCS \
    "$SYS_DIR/src/ibm_pc_at_5170_vga_sb.sv"

echo "=== 2. Assemble 16-bit Intel 80286 Korobeiniki (Tetris) music ROM ==="
python3 "$SYS_DIR/tb/make_tetris_rom.py" "$WORK_DIR/at_tetris_music.S"
as --32 "$WORK_DIR/at_tetris_music.S" -o "$WORK_DIR/at_tetris_music.o"
ld -m elf_i386 -Ttext=0x0000 --oformat binary "$WORK_DIR/at_tetris_music.o" -o "$WORK_DIR/at_tetris_music.bin"
ls -la "$WORK_DIR/at_tetris_music.bin"

echo "=== 3. Build Verilator 80286 + Sound Blaster 16 audio recorder ==="
# shellcheck disable=SC2086
verilator --cc --exe --build -O3 -Wno-WIDTH -Wno-UNUSEDSIGNAL -Wno-SYNCASYNCNET \
    --top-module at_sound_game_top -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o at_sound_game_runner \
    $CPU_DIR/src/*.sv $SB_SRCS \
    "$SYS_DIR/tb/at_sound_game_top.sv" \
    "$SYS_DIR/tb/at_sound_game_runner.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== 4. Run Intel 80286 RTL + Sound Blaster 16 RTL and record WAV ==="
"$WORK_DIR/obj_dir/at_sound_game_runner" "$WORK_DIR/at_tetris_music.bin" "$WORK_DIR/at_sb16_tetris.wav" 500000
ls -lh "$WORK_DIR/at_sb16_tetris.wav"
