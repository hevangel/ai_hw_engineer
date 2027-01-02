#!/bin/sh
# Build headless SIMH PDP-1 (Type 30) and PDP-7 (Type 340) simulators whose
# display library logs every plotted point instead of drawing it. They are
# the display oracles for the PDP-1 and PDP-7 Am29xx systems.
#
# Usage: sh build.sh SIMH_SOURCE_DIR OUTPUT_DIR
# Writes OUTPUT_DIR/pdp1dpy and OUTPUT_DIR/pdp7dpy. Run them with DPY_LOG=FILE;
# each display_point() call appends "x y level" to FILE (ws_log.c). DPY_CTL=FILE
# drives the Spacewar! control boxes by point count. The simulated display
# device must be enabled ("set dpy enabled").
set -eu
SRC=$(cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$SRC"
SIM="scp.c sim_console.c sim_fio.c sim_timer.c sim_sock.c sim_tmxr.c sim_ether.c
     sim_tape.c sim_disk.c sim_serial.c sim_video.c sim_imd.c sim_card.c"
CF="-O2 -w -std=gnu99 -D_GNU_SOURCE -I. -Idisplay -DUSE_DISPLAY -DDISPLAY_TYPE=DIS_TYPE30 -DPIX_SCALE=RES_HALF"
LF="-Wl,--wrap=display_point -lm -lpthread -ldl -lrt"
P1="PDP1/pdp1_lp.c PDP1/pdp1_cpu.c PDP1/pdp1_stddev.c PDP1/pdp1_sys.c PDP1/pdp1_dt.c
    PDP1/pdp1_drm.c PDP1/pdp1_clk.c PDP1/pdp1_dcs.c PDP1/pdp1_dpy.c"
P18="PDP18B/pdp18b_dt.c PDP18B/pdp18b_drm.c PDP18B/pdp18b_cpu.c PDP18B/pdp18b_lp.c
     PDP18B/pdp18b_mt.c PDP18B/pdp18b_rf.c PDP18B/pdp18b_rp.c PDP18B/pdp18b_stddev.c
     PDP18B/pdp18b_sys.c PDP18B/pdp18b_rb.c PDP18B/pdp18b_tt1.c PDP18B/pdp18b_fpp.c
     PDP18B/pdp18b_g2tty.c PDP18B/pdp18b_dr15.c PDP18B/pdp18b_dpy.c"
# shellcheck disable=SC2086
gcc $CF -IPDP1 $SIM $P1 display/display.c "$HERE/ws_log.c" $LF -o "$OUT/pdp1dpy"
# shellcheck disable=SC2086
gcc $CF -DPDP7 -IPDP18B $SIM $P18 display/display.c display/type340.c "$HERE/ws_log.c" $LF -o "$OUT/pdp7dpy"
echo "built $OUT/pdp1dpy $OUT/pdp7dpy"
