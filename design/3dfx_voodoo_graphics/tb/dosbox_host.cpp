// Headless libretro frontend for offline MMIO capture. Discard audio and video.
#include "libretro.h"
#include <cstdio>
#include <cstring>
#include <cstdarg>
#include <unistd.h>

static char cwd[4096];
static bool done = false;
static void log_message(retro_log_level, const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    vfprintf(stderr, fmt, args);
    va_end(args);
}
static bool environment(unsigned code, void *data) {
    switch (code) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        *(const char **)data = cwd;
        return true;
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
        ((retro_log_callback *)data)->log = log_message;
        return true;
    case RETRO_ENVIRONMENT_SHUTDOWN: done=true; return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        auto *var = (retro_variable *)data;
        if (!strcmp(var->key,"dosbox_pure_voodoo")) var->value="4mb";
        else if (!strcmp(var->key,"dosbox_pure_voodoo_perf")) var->value="0";
        else if (!strcmp(var->key,"dosbox_pure_cycles")) var->value="77000";
        else return false;
        return true;
    }
    default: return false;
    }
}
#ifdef LIVE
extern "C" bool live_ok();
static const char *last_frame="reference_68.rgb565";
#else
static const char *last_frame="reference_137.rgb565";
#endif
static bool half_open;
extern "C" bool sst_half_open() { return half_open; }
int main(int argc, char **argv) {
    half_open=argc==3 && !strcmp(argv[2],"--mame-clip");
    if ((!half_open && argc!=2) || !getcwd(cwd,sizeof(cwd))) return 2;
    retro_set_environment(environment);
    retro_set_input_poll([](){});
    retro_set_input_state([](unsigned,unsigned,unsigned,unsigned)->int16_t{return 0;});
    retro_set_audio_sample([](int16_t,int16_t){});
    retro_set_audio_sample_batch([](const int16_t *,size_t n){return n;});
    retro_set_video_refresh([](const void *, unsigned, unsigned, size_t){});
    retro_init();
    retro_game_info game={argv[1],nullptr,0,nullptr};
    if (!retro_load_game(&game)) return 1;
    for (int frame=0;frame<1200 && !done;++frame) {
        retro_run();
        if (!access(last_frame,F_OK)) break;
    }
    retro_unload_game();
    retro_deinit();
#ifdef LIVE
    if (!live_ok()) return 1;
#endif
    return access(last_frame,F_OK) ? 1 : 0;
}
