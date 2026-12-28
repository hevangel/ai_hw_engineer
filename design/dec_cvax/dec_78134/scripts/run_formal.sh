#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78134] Running SymbiYosys formal verification..."
if command -v sby >/dev/null 2>&1; then
    (cd "$DESIGN_DIR/formal" && sby -f dec_78134.sby)
else
    docker run --rm -v "$REPO_ROOT:/workspace" -w /workspace/design/dec_cvax/dec_78134/formal "$DOCKER_IMG" sby -f dec_78134.sby
fi
echo "[dec_78134] Formal PASSED."
