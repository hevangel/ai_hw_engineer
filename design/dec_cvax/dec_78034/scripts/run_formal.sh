#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78034] Running SymbiYosys formal verification (8 tasks)..."
if command -v sby >/dev/null 2>&1; then
    (cd "$DESIGN_DIR/formal" && sby -f dec_78034.sby)
else
    docker run --rm -v "$REPO_ROOT:/workspace" -w /workspace/design/dec_cvax/dec_78034/formal "$DOCKER_IMG" sby -f dec_78034.sby
fi
echo "[dec_78034] Formal PASSED."
