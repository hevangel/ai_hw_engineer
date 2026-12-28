#!/bin/sh
# Build the freestanding SPARC V8 C workload using clang --target=sparc-unknown-elf
# and cross-generate expected output words using native host gcc.
set -eu

SW_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TMP_DIR="$SW_DIR/build_tmp"
mkdir -p "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== Compiling crt0.S and workload.c with clang (SPARC V8) ==="
clang --target=sparc-unknown-elf -mcpu=v8 -c "$SW_DIR/crt0.S" -o "$TMP_DIR/crt0.o"
clang --target=sparc-unknown-elf -mcpu=v8 -O2 -ffreestanding -fno-builtin -c "$SW_DIR/workload.c" -o "$TMP_DIR/workload.o"
clang --target=sparc-unknown-elf -mcpu=v8 -O2 -ffreestanding -fno-builtin -S "$SW_DIR/workload.c" -o "$TMP_DIR/workload.s"

echo "=== Checking generated SPARC V8 assembly includes mul/div/save/restore ==="
grep -qE '\bsmul\b|\bumul\b' "$TMP_DIR/workload.s"
grep -qE '\bsdiv\b|\budiv\b' "$TMP_DIR/workload.s"
grep -qE '\bsave\b' "$TMP_DIR/workload.s"
grep -qE '\brestore\b' "$TMP_DIR/workload.s"
echo "Verified smul/umul/sdiv/udiv/save/restore emitted by clang"

echo "=== Linking workload.hex ==="
python3 "$SW_DIR/link_sparc.py" "$SW_DIR/workload.hex" "$SW_DIR/workload_meta.json" "$TMP_DIR/crt0.o" "$TMP_DIR/workload.o"

echo "=== Building and running host gcc reference (-DHOST_REF) ==="
gcc -O2 -DHOST_REF "$SW_DIR/workload.c" -o "$TMP_DIR/workload_host"
"$TMP_DIR/workload_host" > "$SW_DIR/workload_expected.json"
cat "$SW_DIR/workload_expected.json"
