/* Headless window system for SIMH's display library: draws nothing and
/* Tested with SIMH commit 698dc8a1b2135ab03f1da0be9ee44b5f1beeadc6. */
   records every point the simulated display plots (display_point, wrapped
   with -Wl,--wrap=display_point) to the file named by $DPY_LOG, as
   "x y level" lines, in plotting order. */
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
int ws_lp_x = -1, ws_lp_y = -1;
static int dummy_color;
static FILE *logf;
int ws_init(const char *name, int xp, int yp, int colors, void *dptr) {
  const char *p = getenv("DPY_LOG");
  if (p && !logf) logf = fopen(p, "w");
  return 1;
}
void ws_shutdown(void) { if (logf) fflush(logf); }
void *ws_color_rgb(int r, int g, int b) { return &dummy_color; }
void *ws_color_black(void) { return &dummy_color; }
void *ws_color_white(void) { return &dummy_color; }
void ws_display_point(int x, int y, void *c) {}
void ws_sync(void) { if (logf) fflush(logf); }
int ws_poll(int *valp, int maxus) { return 1; }
void ws_beep(void) {}
unsigned long os_elapsed(void) {
  static struct timeval t0; struct timeval t; static int init;
  gettimeofday(&t, 0);
  if (!init) { t0 = t; init = 1; }
  return (unsigned long)((t.tv_sec - t0.tv_sec) * 1000000 + (t.tv_usec - t0.tv_usec));
}
int __real_display_point(int x, int y, int level, int color);
int __wrap_display_point(int x, int y, int level, int color) {
  if (!logf) { const char *p = getenv("DPY_LOG"); if (p) logf = fopen(p, "w"); }
  if (logf) fprintf(logf, "%d %d %d\n", x, y, level);
  return __real_display_point(x, y, level, color);
}
