"""Insert MMIO and back-buffer observers in a private copy of DOSBox Pure."""
from hashlib import sha256
from pathlib import Path
import sys
import zipfile

demo = Path(sys.argv[1])
if sha256(demo.read_bytes()).hexdigest() != "4ffd686c7cc21513abd5bc352057314ed6bcf5519acd532987807d29a8cdfd72":
    raise SystemExit("Unexpected Tomb Raider demo, see README.md")
with zipfile.ZipFile(demo) as files:
    files.extractall("game")

source = Path("core/src/hardware/voodoo.cpp")
if sha256(source.read_bytes()).hexdigest() != "53e62126775ccedfeeb8786197bcd7ef4691c45e4d0ae2b293ab4a0ba75eac33":
    raise SystemExit("Unexpected DOSBox Pure source")
code = source.read_bytes()
writers = {
    b"static void voodoo_w(UINT32 offset, UINT32 data, UINT32 mask) {": b"""
    static FILE *log = fopen("sst1.trace", "wb");
    static unsigned count = 0;
    if (log && count++ < 5000000) {
        UINT32 line[3] = {offset*4, data, mask};
        fwrite(line, sizeof(line), 1, log);
        if ((offset&255) == 0x128/4) fflush(log);
    }
""",
    b"static void swapbuffer(voodoo_state *v, UINT32 data)\n{": b"""
    static unsigned swaps = 0;
    unsigned number = swaps++;
    if (number >= 60 && number < 70 && v->fbi.ram && v->fbi.rowpixels >= 640 &&
        v->fbi.rgboffs[v->fbi.backbuf] + 480*v->fbi.rowpixels*2 <= v->fbi.mask+1) {
        char path[64];
        snprintf(path, sizeof(path), "reference_%u.rgb565", number);
        FILE *dump = fopen(path, "wb");
        if (dump) {
            for (unsigned y=0; y<480; ++y)
                fwrite(v->fbi.ram + v->fbi.rgboffs[v->fbi.backbuf] + 2*y*v->fbi.rowpixels, 2, 640, dump);
            fclose(dump);
        }
    }
""",
}
for marker, observer in writers.items():
    if code.count(marker) != 1:
        raise SystemExit("Unknown capture location")
    code = code.replace(marker, marker + observer)
source.write_bytes(code)
