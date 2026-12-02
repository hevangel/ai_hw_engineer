#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
rm -rf "$DESIGN_DIR/work/formal/amd_am29524_bmc" "$DESIGN_DIR/work/formal/amd_am29524_prove" "$DESIGN_DIR/work/formal/amd_am29524_cover"
(cd "$DESIGN_DIR/formal" && sby -f amd_am29524.sby)
mv "$DESIGN_DIR/formal/amd_am29524_bmc" "$DESIGN_DIR/formal/amd_am29524_prove" "$DESIGN_DIR/formal/amd_am29524_cover" "$DESIGN_DIR/work/formal/"
