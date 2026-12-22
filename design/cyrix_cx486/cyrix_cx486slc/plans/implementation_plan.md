# Cx486SLC implementation plan

1. Reuse the shared 386 core (486 profile), prefetch queue and bus unit.
2. Add the configuration registers, 1 KB cache and front end in `../../common/src`.
3. Wire the top `cyrix_cx486slc` to the documented pins and reset values.
4. Verify per the test and formal plans.

All steps are done. Open items are listed in the final report.
