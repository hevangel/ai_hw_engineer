#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESIGN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$DESIGN_DIR/../../.." && pwd)"
DOCKER_IMG="hevangel/ai-hw-engineer:latest"

SRC_FILES=(
    "design/dec_vax/microvax_78132/src/dec_78132_pkg.sv"
    "design/dec_vax/microvax_78132/src/dec_78132_addsub.sv"
    "design/dec_vax/microvax_78132/src/dec_78132_muldiv.sv"
    "design/dec_vax/microvax_78132/src/dec_78132_cvt.sv"
    "design/dec_vax/microvax_78132/src/dec_78132.sv"
    "design/dec_vax/microvax_78032/src/dec_vax_pkg.sv"
    "design/dec_vax/microvax_78032/src/dec_78032_decode.sv"
    "design/dec_vax/microvax_78032/src/dec_78032_ifetch.sv"
    "design/dec_vax/microvax_78032/src/dec_78032_alu.sv"
    "design/dec_vax/microvax_78032/src/dec_78032_mmu.sv"
    "design/dec_vax/microvax_78032/src/dec_78032.sv"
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
