#!/bin/sh
# Formal proofs: functional core (prove, prove_alu, cover, bmc) and the native
# pin-level top (prove with a free core stub, cover, bmc).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
(cd "$ROOT/formal" && sby -f intel_8008.sby prove prove_alu cover bmc)
(cd "$ROOT/formal" && sby -f intel_8008_native.sby prove cover bmc)
