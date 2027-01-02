# Tools for finding errors

Run them from the design folder. `scripts/run_sim.sh` has to have worked before.

| File | Use |
| --- | --- |
| `planted_2.py [NUMBER ...]` | Plants the faults of step 2 one by one in copies under `work/planted` and checks that the named test or proof finds each. Number 0 is the unchanged design. It has to pass, or nothing else runs |
| `planted_3.py [NUMBER ...]`, `planted_4.py [NUMBER ...]`, `planted_5.py [NUMBER ...]`, `planted_6.py [NUMBER ...]`, `planted_7.py [NUMBER ...]`, `planted_8.py [NUMBER ...]`, `planted_9.py [NUMBER ...]`, `planted_10.py [NUMBER ...]` | The same for steps 3 to 6, 7a, 7b, 7c and 8a. All of one step take 15 to 40 minutes with four processors. `JOBS`: how many at the same time |

"Found" means that a comparison of the test failed (`AssertionError`) or a proof failed. A build error, a timeout or a crash of the
test does not count.
