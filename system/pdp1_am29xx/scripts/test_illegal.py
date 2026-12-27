#!/usr/bin/env python3
"""Unused opcodes (00, 05, 06, 17, 36) and shifts with an undefined subcode
(00, 04, 10, 14, nonzero count) halt with the illegal indication
(spec A9), executed directly and through xct, with and without the
indirect bit. The machine must stop at the instruction after the illegal
one with AC untouched. SIMH halts on opcode 00 ("Undefined instruction");
its other unused opcodes stop only when STOP_INST is set, so they are
checked against the spec here, not against SIMH."""
import json, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
ok = True
n = 0
words = [(op << 13) | ind | 0o205 for op in (0o00, 0o05, 0o06, 0o17, 0o36) for ind in (0, 0o10000)]
words += [(0o33 << 13) | (sub << 9) | 0o001 for sub in (0o00, 0o04, 0o10, 0o14)]
for word in words:
    for via_xct in (False, True):
        img = ["0000 700001", "0001 %06o" % (0o100050 if via_xct else word), "0002 700002",
               "0003 760400", "0050 %06o" % word, "0205 000205"]
        (W / "ill.hex").write_text("\n".join(img) + "\n")
        r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "ill.hex"),
                            "--trace", str(W / "ill.trace"), "--max-micro", "400"],
                           capture_output=True, text=True, check=True)
        st = json.loads(r.stdout.splitlines()[0])
        good = st["illegal"] == 1 and st["halted"] == 1 and st["pc"] == 2 and st["ac"] == 1
        n += 1
        if not good:
            ok = False
            print(f"illegal: FAIL word {word:06o}{' via xct' if via_xct else ''}: {st}")
print(f"illegal: {'PASS' if ok else 'FAIL'} ({n} cases halt with the illegal indication)")
sys.exit(0 if ok else 1)
