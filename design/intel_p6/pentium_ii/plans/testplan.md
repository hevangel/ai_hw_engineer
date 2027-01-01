# Verification plan

Exercise all 256 opcode bytes. For each supported operation compare the
complete output with inline assembly on an MMX host. Cross boundary values
and exercise random operands with a fixed seed. Include zero, lane widths,
overshifts with high count bits, saturation, mixed signs and multiplication
overflow. Require invalid and zero output for every other encoding.
Later exercise real MMX software and x87 transitions in CPU lockstep,
including wrong-path execution, faults and interrupted memory accesses.

The coverage runner also iterates all 65,536 byte pairs on eight
operations. Each lane uses a different fixed offset modulo 256, preserving
exhaustive coverage per lane. This measures input coverage for byte
arithmetic and comparison. It does not measure line or toggle coverage.

The execution bench crosses every second opcode byte with every ModR/M
value in the MMX candidate interface. It checks the memory descriptor,
write enables, destination, data, TOP and empty bits, including seven
nonzero combinations of EM, TS and pending MF on each legal form.
It compares all immediate counts against native register-count shifts.
A separate sequence uses host FXSAVE snapshots before and after each
operation with nonzero initial TOP. The host saves and restores its own
context. The target does not need FXSAVE support to run this experiment.
