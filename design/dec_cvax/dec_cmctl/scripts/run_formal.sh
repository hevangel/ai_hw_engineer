#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_cmctl] Running SymbiYosys formal verification..."
if command -v sby >/dev/null 2>&1; then
    (cd "$DESIGN_DIR/formal" && sby -f dec_cmctl.sby)
else
    docker run --rm -v "$REPO_ROOT:/workspace" -w /workspace/design/dec_cvax/dec_cmctl/formal "$DOCKER_IMG" sby -f dec_cmctl.sby
fi
echo "[dec_cmctl] Formal PASSED."
