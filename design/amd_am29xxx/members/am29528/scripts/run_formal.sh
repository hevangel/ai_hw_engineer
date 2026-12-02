#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
rm -rf "$DESIGN_DIR/work/formal/amd_am29528_bmc" "$DESIGN_DIR/work/formal/amd_am29528_prove" "$DESIGN_DIR/work/formal/amd_am29528_cover"
(cd "$DESIGN_DIR/formal" && sby -f amd_am29528.sby)
mv "$DESIGN_DIR/formal/amd_am29528_bmc" "$DESIGN_DIR/formal/amd_am29528_prove" "$DESIGN_DIR/formal/amd_am29528_cover" "$DESIGN_DIR/work/formal/"
