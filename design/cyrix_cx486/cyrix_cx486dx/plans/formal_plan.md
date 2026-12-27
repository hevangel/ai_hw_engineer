# Cx486DX formal plan

`../../common/scripts/run_formal.sh` checks the DX configuration variant to 12
cycles: port claiming, no non-cacheable or CCR0 outputs, and SMI_LOCK holding
the locked registers. These are bounded checks. The core, cache and FPU reused
from other designs are not re-proved here.
