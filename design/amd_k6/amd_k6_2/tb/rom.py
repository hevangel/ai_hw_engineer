#!/usr/bin/env python3
"""Writes the reciprocal table as C++ for tb/threednow.h. usage: rom.py OUTPUT"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import tables

rows = tables.tables()
with open(sys.argv[1], "w") as out:
    out.write('#include "threednow.h"\nnamespace threednow {\n')
    for n, name in enumerate(("base", "diff")):
        out.write("const u32 rom_%s[3][1024] = {%s};\n" % (name, ",\n".join("{%s}" % ",".join(map(str, r[n])) for r in rows)))
    out.write("}\n")
