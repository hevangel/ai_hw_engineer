# Cx486DLC formal plan

`../../common/scripts/run_formal.sh` runs bounded model checking with the Yosys
SAT engine:

- Configuration registers, 12 cycles: only ports 22h/23h are claimed, each 23h
  access needs its own 22h write, and memory stays non-cacheable until NCR1 is
  written.
- Cache, 10 cycles, scaled to 2 sets per way: a valid byte at an arbitrary
  address holds the last value written, and flush and invalidation drop lines.

These are bounded checks, not proofs. The front end, core and bus unit are not
covered formally here.
