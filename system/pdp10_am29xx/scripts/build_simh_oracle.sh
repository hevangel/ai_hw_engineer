#!/bin/sh
# Build the SIMH KA10 used as the oracle: SIMH at a pinned commit with one
# change to its event queue (scripts/simh_event_catchup.py).
#
# SIMH processes its event queue only at instruction boundaries and after
# effective-address steps, so an event can be processed a few counts after
# it fell due. SIMH's catch-up code then dropped those counts: every event
# behind it in the queue became due that much later. The KA10 always has
# its wall-clock-calibrated line clock in the queue, so device completions
# moved by an instruction or two from run to run, depending on host speed.
# With the change the counts are kept, each event stays due at its own
# time, and runs are repeatable.
#
# Usage: sh scripts/build_simh_oracle.sh [DIR]   (default work/ext/simh)
# Then:  SIMH_PDP10=DIR/BIN/pdp10-ka sh scripts/run_all.sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
DIR=${1:-$SYSTEM/work/ext/simh}
COMMIT=698dc8a1b2135ab03f1da0be9ee44b5f1beeadc6
if [ ! -d "$DIR/.git" ]; then
  git clone -q https://github.com/simh/simh.git "$DIR"
fi
git -C "$DIR" checkout -q --force "$COMMIT"
python3 -I "$SYSTEM/scripts/simh_event_catchup.py" "$DIR/scp.c"
(cd "$DIR" && yes n | make pdp10-ka TESTS=0 >/dev/null)
echo "built $DIR/BIN/pdp10-ka"
