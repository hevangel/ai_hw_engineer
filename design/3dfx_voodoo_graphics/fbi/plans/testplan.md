# Simulation plan

Use exact rational scanline intersections for expected coverage, separately
from the RTL edge increments. Compare every accepted coordinate and RGB565
value in order. Exercise both windings, fractional and extreme coordinates,
shared edges, clipping, empty and masked draws, unsupported writes, reset
and stalls including delayed register restoration. Bound every run.
Check a color-only clear using the actual Glide clip and clear functions
with the hardware write macro redirected to a trace.
