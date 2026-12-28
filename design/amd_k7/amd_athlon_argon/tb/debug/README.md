# Tools for finding errors

Run them from the design folder. `scripts/run_sim.sh` has to have worked before.

| File | Use |
| --- | --- |
| `planted_2.py [NUMBER ...]` | Plants the faults of step 2 one by one in copies under `work/planted` and checks that the named test or proof finds each. Number 0 is the unchanged design. It has to pass, or nothing else runs |
| `planted_3.py [NUMBER ...]` | The same for step 3. All take about 15 minutes with four processors |

"Found" means that a comparison of the test failed (`AssertionError`) or a proof failed. A build error, a timeout or a crash of the
test does not count.
