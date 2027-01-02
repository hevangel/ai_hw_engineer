"""Compile original GLQuake draws and Glide triangle setup into a trace producer."""
from hashlib import sha256
from pathlib import Path
import subprocess
import sys


def lines(path, digest):
    data = Path(path).read_bytes().replace(b"\r\n", b"\n")
    if sha256(data).hexdigest() != digest:
        raise SystemExit(f"Unexpected {path}, see pinned sources in README.md")
    return data.decode("latin1").split("\n")


root = Path(sys.argv[1])
gx = lines(root / "glide/src/gxdraw.c", "d9b13f8b5886a4c47f1713b0bd61c1f5b6da402cdd27998fd3cee7d1fa5e7127")
draw = lines(sys.argv[2], "fa8cc2ebf30117aaba6b7992ee144423f00a71466c9234644c401f8eea8bba6e")
# Preserve the original bit reinterpretation and pointer width on LP64.
setup = "\n".join(gx[362:522]).replace("*(long *)", "*(int32_t *)")
setup = setup.replace("(int)(p)", "(intptr_t)(p)")
calls = "\n".join(draw[604:627] + draw[750:768] + draw[776:795])
source = Path("tb/quake_adapter.c.in").read_text()
source = source.replace("@SETUP@", setup).replace("@DRAWS@", calls)
Path("work/quake.c").write_text(source)
subprocess.run(["cc", "-std=c11", "-fno-strict-aliasing", "work/quake.c",
                "-o", "work/quake"], check=True)
with Path("work/quake.trace").open("w") as out:
    subprocess.run(["work/quake"], stdout=out, check=True)
