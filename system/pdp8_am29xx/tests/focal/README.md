# FOCAL test material

`lunar.fc` is the *Lunar Module* program as printed in DEC's "FOCAL
Demonstration Programs" (DEC-08-XJFA-D, 1970), pages 2-13 and 2-14, typed
line by line. Source scan:
https://www.softwarepreservation.org/projects/FOCAL/doc/DEC-08-XJFA-D__FOCAL_Demonstration_Programs__1970.pdf
(SHA-256 8807f48c95ef502cc8cb907450c060e2f7ea41f8c706e60f10741c6efa2b2304).

Transcription notes:
- The up-arrow (exponent) is written `^`, the ASCII code the ASR-33 sends for it.
- The listing's "C-FOCAL,1969" header line, which FOCAL prints itself, is left out.
- The listing uses a proportional typeface, so the number of blanks inside
  quoted strings is an estimate (spec assumption A15).

`scripts/run_focal.py` types this file into FOCAL on the RTL and on SIMH and
compares the printed output.
