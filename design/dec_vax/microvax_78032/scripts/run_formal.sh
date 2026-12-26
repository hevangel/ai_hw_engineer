#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[microvax_78032] Running SymbiYosys formal verification..."
if command -v sby >/dev/null 2>&1; then
    (cd "$DESIGN_DIR/formal" && sby -f dec_78032.sby)
else
    docker run --rm -v "$REPO_ROOT:/workspace" -w /workspace/design/dec_vax/microvax_78032/formal "$DOCKER_IMG" sby -f dec_78032.sby
fi
echo "[microvax_78032] Formal PASSED."
