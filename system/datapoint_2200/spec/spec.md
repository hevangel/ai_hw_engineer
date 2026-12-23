# datapoint_2200 specification

Status: scope not yet defined.

## Historical sources and provenance

Record sourced introduction dates, reference manuals and firmware provenance.
Store reference material under `reference/` where licensing permits; document
how to obtain firmware without committing copyrighted downloads.

## Hardware and integration

Define chip designs, clocks, reset, buses, address maps, memory, peripherals
and connections. Record unsupported behavior and assumptions explicitly.

## Host interface

Define the front panel, storage/media bridge, user input and waveform capture.
Follow [the host interface convention](../../HOST.md): list the simulator's
line-protocol commands, the run unit and its real-machine rate (`real_rate`),
the drain fields, the `/api/control` actions and the default port. Record
the reason for any departure from the convention.

## Acceptance criteria

Define observable behavior and authentic software required for validation.
