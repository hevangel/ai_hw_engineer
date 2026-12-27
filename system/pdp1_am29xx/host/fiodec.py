"""Console typewriter model: FIO-DEC (concise) codes to text.

The PDP-1 sends six-bit codes to the typewriter; the typewriter, not the
processor, holds the case (upper case 074, lower case 072) and ribbon colour
(black 034, red 035) and acts on carriage return (077), tab (036) and
backspace (075). This module is the host side of that typewriter.

ASSUMPTION: the character table is SIMH's pdp1_stddev.c fiodec_to_ascii, the
same table the SIMH typewriter uses, with ASCII stand-ins for characters the
Soroban/Flexowriter type sphere has and ASCII lacks (overline as '~', times
as '*', and so on). Codes the table leaves blank print nothing, as in SIMH.
"""

LOWER = (" 1234567"
         "89\0\f\0\0\0\0"
         "0/stuvwx"
         "yz\0,\0\0\t\0"
         "@jklmnop"
         "qr\0\0-)\\("
         "\0abcdefg"
         "hi\0.\0\b\0\n")
UPPER = (" \"'~#!&<"
         ">^\0\0\0\0\0\0"
         "`?STUVWX"
         "YZ\0=\0\0\t\0"
         "_JKLMNOP"
         "QR\0\0+]|["
         "\0ABCDEFG"
         "HI\0*\0\b\0\n")
UC, LC, BLACK, RED, CR = 0o74, 0o72, 0o34, 0o35, 0o77


def typewriter(codes, ribbon_marks=False):
    """Text a typewriter prints for a sequence of codes. With ribbon_marks,
    ribbon changes are shown as [red]/[black] lines (SIMH's "set tto et")."""
    out, upper, ribbon = [], False, BLACK
    for c in codes:
        c &= 0o77
        if c == UC:
            upper = True
        elif c == LC:
            upper = False
        elif c in (BLACK, RED):
            if ribbon_marks and c != ribbon:
                out.append("[red]\r\n" if c == RED else "[black]\r\n")
            ribbon = c
        elif c == CR:
            out.append("\r\n")
        else:
            ch = (UPPER if upper else LOWER)[c]
            if ch != "\0":
                out.append(ch)
    return "".join(out)
