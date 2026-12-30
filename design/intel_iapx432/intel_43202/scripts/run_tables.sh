#!/bin/sh
# Check the tables of the specification.
set -eu
cd "$(dirname "$0")/.."
for f in formats object_faults ipcs fp float; do python3 "scripts/check_$f.py"; done
