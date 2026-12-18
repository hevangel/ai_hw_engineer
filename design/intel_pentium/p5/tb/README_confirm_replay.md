# P5 replay confirmation

`confirm_replay.py` automates the long archive replay and exact-stop check
using the PR #464 trace exporter and PR #466 diagnostic. It uses an existing
reference archive, an already built `Vtb_scalar`, and the authorized disk
image. It does not start Unicorn or modify the source archive, bench, or
expected checkpoint.

Run the media-independent tests from `design/intel_pentium/p5`:

```sh
python3 -m unittest discover -s tb -p 'test_confirm_replay.py' -v
python3 -m py_compile tb/confirm_replay.py tb/test_confirm_replay.py
```

## Run against a long reference archive

The archive must contain `disk.trace`, `disk.mem`, `disk.hex`, and `vga.hex`.
Choose an output path that does not exist or is empty. Each run creates a
separate `long/` and, for a candidate failure, `exact/` directory, each with
its own `work/` fixture directory and complete `verilator.log`. The long
failure report is saved as `long/diagnosis.md`; `result.json` records a compact
summary and is also printed to stdout. Keep generated archive, disk and replay
files under the ignored `work/` directory.

With the authorized BIOS, VGA ROM and disk set as described in the P5
[README](../README.md), record the long archive if it is not already present
and build the scalar bench without `P5_DISK`:

```sh
python3 tb/oracle.py "$P5_BIOS" "$P5_VGA_ROM" "$P5_DISK" \
  --record-reference --budget 1501890 \
  --output-dir work/reference/doom-1501890

env -u P5_DISK ./scripts/run_scalar.sh
```

Then run the replay and confirmation workflow:

```sh
python3 tb/confirm_replay.py \
  --archive work/reference/doom-1501890 \
  --bench "$PWD/work/scalar/Vtb_scalar" \
  --disk "$P5_DISK" \
  --output-dir work/replay/confirm-1436869 \
  --retirement-budget 1501890
```

At the current checkpoint, the expected first unsupported instruction is
reference retirement `1436869`, physical PC `1D957h`, opcode `83h`
(`ADD word ptr [BP-18h],08h`). The long replay must first fail at that same zero-based
retirement with `retire=0` and `unsupported=1`, and the logged PC and opcode
must match the reference row. The tool exports exactly 1,436,869 retirements,
reruns the same bench and accepts the stop only if the complete run exits zero
and prints the exact `PASS disk: 1436869 retirements, stopped at 0001d957 opcode 83`
checkpoint. The bench's existing final disk assertions remain active for both
replays.

The result status is one of:

- `confirmed_stop`: the first long-run failure matched the reference row and
  the exact-prefix replay passed every bench check at that checkpoint.
- `budget_completed`: the long prefix passed cleanly. This reports budget
  completion and does not claim a newly confirmed stop.
- `rejected` or `error`: a replay timed out, failed another check, produced a
  malformed or mismatched log, or the destination was stale. Inspect the
  preserved logs and `result.json`.

The CLI fails closed on a prior memory error, a mismatched step/PC/opcode,
anything other than the first `retire=0 unsupported=1` failure, a nonzero
exact replay, an incorrect PASS count or stop, and a missing or malformed
diagnostic. It never edits trace checkpoints or skips the scalar bench's
assertions. A clean long budget result is not promoted to `confirmed_stop`.

The automated test uses tiny synthetic archives and a fake executable. No
guest media is needed for the test; a real archive replay still requires the
external ROMs and disk image described in the P5 README.
