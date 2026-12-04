# Independent oracle and vector generator

[`scripts/gen_vectors.py`](../scripts/gen_vectors.py) decodes Am9512 operands
using the binary format in AMD's 1980 guide, pp. 4-32 to 4-33. It evaluates
NOS op TOS with Python `Fraction` and quantizes the exact result once. The
encoder locates the binary exponent by comparing the ratio with powers of
two. Integer quotient and remainder determine which significand is closer.
At an exact halfway point, the even significand wins. The calculation uses
unbounded integers and does not emulate the RTL's alignment shifts,
guard/round/sticky accumulator or restoring divider.

The oracle applies the [specified exponent policy](../spec/spec.md#exponent-overflow-and-underflow)
and the documented stack effects of all 16 commands. The generator writes
`work/vectors.txt` with one line per test.

```text
opcode initial_stack expected_stack status name
```

The C++ bench consumes the file through the real byte interface. It also
runs pin sequences and compares nine literal results from the guide's
Table 3, p. 4-30. The table fixtures bypass the Python generator.

The default run uses 12,000 random cases at seed 9512. Add/subtract often
uses small exponent differences or differences close to the precision,
exercising cancellation, guard bits and discarded tails. The balance
covers the full finite exponent range. Directed cases exercise every
command with both values of the service-request bit.

```sh
sh design/amd_am9512/scripts/run_sim.sh --random 20000 --seed 1
```

The vectors check the functional reconstruction. The original execution
times, electrical timing and undocumented silicon behavior require separate
evidence.
