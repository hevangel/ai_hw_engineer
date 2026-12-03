#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TASK=${1:-all}
mkdir -p "$HERE/work/formal"
run_task() {
    echo "=== Am9517 formal $1 ==="
    (cd "$HERE/formal" && sby -f -d "$HERE/work/formal/$1" amd_am9517.sby "$1")
}
case "$TASK" in
    all) run_task bmc; run_task prove; run_task cover; run_task bmc_a; run_task prove_a; run_task cover_a ;;
    bmc|prove|cover|bmc_a|prove_a|cover_a) run_task "$TASK" ;;
    *) echo "Expected all, bmc, prove, cover, bmc_a, prove_a or cover_a" >&2; exit 2 ;;
esac
