#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. scripts/sources.sh
verilator --lint-only -Wall --top-module amd_am5x86 "${includes[@]}" "${shared[@]}" "${chip[@]}"
printf '%s\n' "PASS: lint"
