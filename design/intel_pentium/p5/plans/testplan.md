# Code-read simulation

Cross four starting quadwords with both values of internal eligibility,
both KEN# levels at the first transfer, and continuous or delayed BRDY#.
Use Intel 241428-003 tables 6-10 and 6-12 as the oracle, transcribing
the four permutations directly. Vary KEN# after acceptance and drive
distinct beat payloads. Check T1, T2, completion timing, address stability,
single-word placement and the entire line on a fill. Abort a partial
fill, then issue a cache-disabled read at the reset address.

Drive p5_fetch through its bus pins. Check the reset vector, exact bytes,
stalls, line and quadword boundaries, hits with fills disabled, replacement
of three colliding addresses, KEN# denial, reset and redirects during a miss.
