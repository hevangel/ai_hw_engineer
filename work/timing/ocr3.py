import os
import re

os.environ["OMP_NUM_THREADS"] = "8"
import glob

import pymupdf
from rapidocr_onnxruntime import RapidOCR

ocr = RapidOCR()
ocr_dir = os.path.abspath("ocr2")
os.makedirs(ocr_dir, exist_ok=True)
skip = {"74LS00.pdf", "74LS04.pdf", "74LS195.pdf"}
LOG = os.path.abspath("ocr2prog.log")


def contained_path(base, rel):
    """Resolve rel against base and verify it stays inside base."""
    root = os.path.abspath(base)
    full = os.path.abspath(os.path.join(root, rel))
    if os.path.relpath(full, root).startswith('..'):
        raise SystemExit('refusing to write outside %s' % root)
    return full


def log_line(message):
    from pathlib import Path
    log_path = Path(LOG)
    prev = log_path.read_text(encoding="utf8") if log_path.exists() else ""
    log_path.write_text(prev + message + "\n", encoding="utf8")


log_line("started")
for f in sorted(glob.glob("ds/74LS*.pdf")):
    part = os.path.basename(f).replace(".pdf", "")
    if os.path.basename(f) in skip:
        continue
    # only plain file names may become output names (no separators, no parent segments)
    if not re.fullmatch(r"[A-Za-z0-9._()-]+", part):
        continue
    d = pymupdf.open(f)
    for pi in range(2, min(d.page_count, 9)):
        out = contained_path(ocr_dir, "%s_p%d.txt" % (part, pi + 1))
        if os.path.exists(out) and os.path.getsize(out) > 200:
            continue
        pix = d[pi].get_pixmap(dpi=110)
        pix.save("tmp3.png")
        try:
            res, _ = ocr("tmp3.png")
        except Exception:
            res = []
        if not res:
            from pathlib import Path
            Path(out).write_text("", encoding="utf8")
            continue
        items = sorted((r[0][0][1], r[0][0][0], r[1]) for r in res)
        lines = []
        cur = []
        y0 = None
        for y, x, t in items:
            if y0 is None or abs(y - y0) <= 8:
                cur.append((x, t))
                y0 = y if y0 is None else y0
            else:
                lines.append(sorted(cur))
                cur = [(x, t)]
                y0 = y
        if cur:
            lines.append(sorted(cur))
        from pathlib import Path
        Path(out).write_text(
            "\n".join(" | ".join(f"{x:.0f}:{t}" for x, t in ln) for ln in lines) + "\n",
            encoding="utf8")
    log_line("done " + part)
log_line("ALL DONE")
