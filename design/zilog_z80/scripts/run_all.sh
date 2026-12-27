#!/bin/sh
# Complete Z80 regression. Stops at the first failure.
#
# Usage: sh design/zilog_z80/scripts/run_all.sh
#
# work/cpm/prelim.com is required (references/README.md says where to get it).
# Z80_CORPUS=<v1 directory of SingleStepTests/z80> adds the instruction corpus.
# Z80_ZEX=1 adds ZEXDOC and ZEXALL, about three hours of processor time.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
step() { echo; echo ">>> $*"; }

step "Lint";                                     sh "$SCRIPT_DIR/run_lint.sh"
step "ALU against the pinned emulator";          sh "$SCRIPT_DIR/run_alu.sh"
step "ALU negative control";                     sh "$SCRIPT_DIR/run_alu.sh" --negative-control
step "Instructions against the pinned emulator"; sh "$SCRIPT_DIR/run_instr.sh"
step "Directed instruction tests";               sh "$SCRIPT_DIR/run_isa.sh"
step "Interrupts and HALT";                      sh "$SCRIPT_DIR/run_int.sh"
step "Native engine";                            sh "$SCRIPT_DIR/run_native.sh"
step "Instruction-timed wrapper";                sh "$SCRIPT_DIR/run_timing.sh"
step "Preliminary exerciser under CP/M";         sh "$SCRIPT_DIR/run_cpm.sh"

skipped=
if [ -n "${Z80_CORPUS:-}" ]; then
    step "SingleStepTests/z80 corpus";           sh "$SCRIPT_DIR/run_corpus.sh"
else
    skipped="$skipped corpus(set Z80_CORPUS)"
fi
if [ "${Z80_ZEX:-0}" = 1 ]; then
    step "ZEXDOC and ZEXALL";                    sh "$SCRIPT_DIR/run_zex.sh"
else
    skipped="$skipped ZEXDOC/ZEXALL(set Z80_ZEX=1)"
fi

step "Formal";                                   sh "$SCRIPT_DIR/run_formal.sh"
step "Synthesis";                                bash "$SCRIPT_DIR/run_synth.sh" generic

echo
[ -z "$skipped" ] || echo "NOT RUN:$skipped"
echo "PASS: Zilog Z80 regression"
