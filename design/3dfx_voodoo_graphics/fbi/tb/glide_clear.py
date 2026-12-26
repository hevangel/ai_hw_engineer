"""Build two original Glide entry points with a logged register bus."""
import hashlib
from pathlib import Path
import subprocess
import sys


def source(path, digest):
    data = (Path(sys.argv[1]) / path).read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"Unexpected {path}, check the Glide revision in README.md")
    # Form feeds in sst.h are not line breaks.
    return data.decode("latin1").split("\n")


header = source("incsrc/sst.h", "3e76c0574e58cb5092672f33bf20464dc1f1c37fffc21d4b2f93ba76ef5e588a")
glide = source("glide/src/gglide.c", "fda82eb84cfc6b6fc585a42d492e0d586d1b4fab08e7f2f3cd762f988cc11944")
# Keep the historical four-byte register spacing even on LP64 hosts.
layout = "\n".join(header[57:68] + header[266:289] + header[431:443] + header[609:699])
layout = layout.replace("unsigned long", "uint32_t").replace("long ", "int32_t ")
shim = r"""
#endif
} Registers;
static Registers regs, *hw = &regs;
typedef uint32_t FxU32, GrColor_t;
typedef uint16_t FxU16;
typedef uint8_t GrAlpha_t;
static struct Context {
    struct {
        struct { FxU32 fbzMode, color1, zaColor, clipLeftRight, clipBottomTop; } fbi_config;
        FxU32 screen_width, screen_height;
        float clipwindowf_xmin, clipwindowf_xmax, clipwindowf_ymin, clipwindowf_ymax;
    } state;
} context, *gc = &context;
#define GR_ENTRY(name, type, args) type name args
#define GR_SET(reg, val) printf("%zx %x\n", (char *)&(reg)-(char *)hw, (unsigned)(val))
#define P6FENCE_CMD(cmd) cmd
#define GR_BEGIN(...)
#define GR_END()
#define GR_END_SLOPPY()
#define GR_DCL_GC
#define GDBG_INFO(...)
#define GDBG_INFO_MORE(...)
#define _grSwizzleColor(ptr) ((void)0)  /* input already ARGB */
"""
driver = """
int main(void) {
    gc->state.screen_width = 16;
    gc->state.screen_height = 12;
    gc->state.fbi_config.fbzMode = SST_ENRECTCLIP | SST_RGBWRMASK;
    grClipWindow(2, 3, 25, 9);
    grBufferClear(0xffff0000, 0, 0);
    return 0;
}
"""
functions = "\n".join(glide[428:499] + glide[739:803])
Path("work/clear.c").write_text("#include <stdint.h>\n#include <stdio.h>\n" +
                                layout + "\n" + shim + functions + driver)
subprocess.run(["cc", "-std=c11", "-o", "work/clear", "work/clear.c"], check=True)
with Path("work/glide.trace").open("w") as out:
    subprocess.run(["work/clear"], stdout=out, check=True)
