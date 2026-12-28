#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
for task in prove cover; do
    "${SBY:-sby}" -f -d "work/mip_$task" formal/sst1_mip.sby "$task"
done
