# Datapoint 2200

A reconstruction of the Computer Terminal Corporation Datapoint 2200, Version I:
the desktop terminal whose instruction set became the Intel 8008. It has no
microprocessor. The processor is bit-serial logic built from standard TTL, and
the main memory is a set of recirculating shift registers. The RTL follows the
original drawings, and the picture, keyboard, cassettes and boot loader are RTL
as well.

The maker's reference manual says the 2200 was introduced "in early 1970". No
announcement from that year was available to confirm the month. Intel's 8008,
which implements the same instruction set, followed in April 1972; the
[comparison](report/datapoint_vs_8008.md) runs all 256 codes on both. Sources,
file hashes and what is known of each feature are in the
[specification](spec/spec.md).

## Web interface and waveform

![Datapoint 2200 web interface with captured processor and memory signals](assets/web-interface-waveform.jpg)

CTOS 3.2 booted from cassette through RESTART, after the command `cat` listed
the tape's four programs. The waveform is 4000 clocks (813 µs) of CTOS waiting
for a key, longer than one revolution of the memory: the narrow pulses are the
fetches, and the time between them is the wait for the next address to come
round. To reproduce it: start the panel with a CTOS image, wait for READY, type
`cat` and ENTER, open **Engineering**, set 4000 clocks and press **Capture
waveform**. The viewer needs the project image's Surfer; without it the FST file
can still be downloaded.

**Machine** shows the terminal: screen, two cassette decks, the five special
keys and their lamps. **Engineering** adds registers, return stack, memory view
and edit, single steps, run to an address, speed and waveform capture. The
browser draws the dots the RTL sends to the tube and forwards keys; it computes
nothing about the machine.

## Run

In the project's tool image, or anywhere with Verilator, a C++ compiler, the
LZ4 headers and Python 3, from the repository root:

```sh
sh system/datapoint_2200/scripts/run_system.sh --tape /path/to/ctos.tap
```

Open <http://localhost:8220/>. With Docker, add `-p 8220:8220`. Without
`--tape`, insert an image in deck 1 and press RESTART. CTOS answers READY after
about half a minute, as the tape runs at its real 7.5 inches a second. Click the
screen and type `cat` to list the tape. **Speed: unlimited** shortens waits only
on a processor faster than the original.

No Datapoint software is included. Dumps of original cassettes are in
[MattisLind/dp2200](https://github.com/MattisLind/dp2200) under `tapes/`; their
copyright status is not stated there.

## Verification and boundaries

```sh
DP2200_TAPES=/path/to/dp2200/tapes DP2200_NETLIST=/path/to/datapoint2200 \
    sh system/datapoint_2200/scripts/run_all.sh
```

The processor matches a simulation of the original board's netlist on every
clock phase for all 256 codes. Datapoint's own processor, display, keyboard and
tape-timing diagnostics run from cassette, and CTOS 3.2 renames a file on its
tape and boots from the result. The two runs that need outside files are
reported as skipped without them.

Main limits: the character shapes are ours, because no dump of the character
ROMs was found; tape is modelled as bits, not as recorded signals; the RTL has
the board's registers but not its individual gates; memory is at most 8K; there
is no Version II, printer or communications adaptor.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
- [Comparison with the Intel 8008](report/datapoint_vs_8008.md)
