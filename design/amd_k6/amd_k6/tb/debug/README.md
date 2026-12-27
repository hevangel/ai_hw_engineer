# Tools for finding errors

Run them from the design folder, after `scripts/run_sim.sh` has built the simulators in `work/`.
They need `capstone` and `unicorn` in `PYTHONPATH` (`run_sim.sh` puts them in `work/python`).

| File | Use |
| --- | --- |
| `seeds.sh FIRST LAST COUNT [part ...]` | New seeds of the random tests; prints totals and what is wrong |
| `trace_core.py SIMULATOR PART SEED COUNT INDEX` | One program of `test_core.py`: what the core reports, and the comparison |
| `trace_task.py SEED INDEX` | One program of `test_tasks.py` with its instructions, beside QEMU's log |
| `planted_STEP.py [names]` | Plants the faults of a step one by one and runs tests until one finds it. `planted_4.py` takes the kind first: `biu`, `proof` or `core` |

`planted_9.py` (Model 7, self-test, boundary scan, clock control) is the latest. Its list `L` has name, file, old text and new text. `CHECK=1` only lists the
faults whose text is no longer in the source; `W` is the number of faults at a time, `S` the folder for copies (default `work/planted`; each takes much disk space).
`unchanged` has to pass first; only then does a result count. A `timeout` or `BUILD` does not count as found. The lists are as they were when their
step ended: later changes made some faults of older steps not applicable, and those were not updated. They use `ccache`.
