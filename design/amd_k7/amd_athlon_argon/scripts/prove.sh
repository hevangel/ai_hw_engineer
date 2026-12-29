# Sourced by run_formal.sh. WORK: the folder for logs, PKG: the package.
WORK=${WORK:-work}
PKG=${PKG:-src/k7_pkg.sv}
export WORK PKG
prove() {   # name, top, files, prove, cover, step or step-cover, options of sat
    local log=$WORK/formal/$1.log free= good="proven: SUCCESS\|no model found: SUCCESS"
    case $4 in *cover) good="model found: FAIL" ;; esac
    # One step from any state: the registers become inputs
    case $4 in step*) free="dffunmap; cutpoint t:\$dff; opt_clean -purge;" ;; esac
    if timeout "${LIMIT:-1500}" "$YOSYS" -Q -p "read_slang --threads 1 -D FORMAL --top $2 $PKG $3;
            hierarchy -check -auto-top; proc; flatten; opt_expr; delete -output w:cov %n; opt_clean -purge; memory_collect; async2sync; chformal -lower; memory_map; opt -full; opt_clean; $free
            sat -set-assumes $5" > "$log" 2>&1 && grep -q "$good" "$log"; then
        echo "PASS: $1"
    else
        tail -n 25 "$log"
        grep "proof did fail" "$log" || true
        echo "FAIL: $1"
        return 1
    fi
}
export -f prove
export YOSYS
