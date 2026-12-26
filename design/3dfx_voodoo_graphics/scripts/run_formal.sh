#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
for task in prove cover; do
    "${SBY:-sby}" -f -d "work/queue_$task" formal/sst1_queue.sby "$task"
    "${SBY:-sby}" -f -d "work/edo_$task" formal/sst1_edo.sby "$task"
done
