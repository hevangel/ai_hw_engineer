#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESIGN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$DESIGN_DIR/../../.." && pwd)"
DOCKER_IMG="hevangel/ai-hw-engineer:latest"

SRC_FILES=(
    "design/dec_cvax/dec_78134/src/dec_78134_pkg.sv"
    "design/dec_cvax/dec_78134/src/dec_78134_addsub.sv"
    "design/dec_cvax/dec_78134/src/dec_78134_muldiv.sv"
    "design/dec_cvax/dec_78134/src/dec_78134_cvt.sv"
    "design/dec_cvax/dec_78134/src/dec_78134.sv"
    "design/dec_cvax/dec_78034/src/dec_cvax_pkg.sv"
    "design/dec_cvax/dec_78034/src/dec_78034_decode.sv"
    "design/dec_cvax/dec_78034/src/dec_78034_ifetch.sv"
    "design/dec_cvax/dec_78034/src/dec_78034_alu.sv"
    "design/dec_cvax/dec_78034/src/dec_78034_mmu.sv"
    "design/dec_cvax/dec_78034/src/dec_78034_cache.sv"
    "design/dec_cvax/dec_78034/src/dec_78034.sv"
)

run_eda() {
    local tool="$1"
    shift
    if command -v "$tool" >/dev/null 2>&1; then
        (cd "$REPO_ROOT" && "$tool" "$@")
    else
        docker run --rm -v "$REPO_ROOT:/workspace" -w /workspace "$DOCKER_IMG" "$tool" "$@"
    fi
}
