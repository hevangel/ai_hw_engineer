#!/bin/sh
# Result checks for the console transcripts of the historical CPU diagnostics.
# usage: check_console.sh cputest CONSOLE
#        check_console.sh exm CONSOLE
# run_console.sh has already required the RTL console to equal the oracle console byte for
# byte; these checks decide whether that common transcript is a pass.
set -eu
MODE=$1
CONSOLE=$2
[ -f "$CONSOLE" ] || { echo "FAIL: console $CONSOLE missing" >&2; exit 1; }
TEXT=$(tr -d '\000\r' < "$CONSOLE")

case "$MODE" in
cputest)
    # SuperSoft Diagnostics II V1.2. Failure strings are the program's own messages (from
    # CPUTEST.COM): "CPU FAILED:", "ERROR COUNT", " ERRORS", "CHECKSUM ERROR--MEMORY MAY BE
    # BAD:", "BUFFER MATH ERROR". A pass is the exact line "CPU TESTS OK" as the last line.
    if printf '%s\n' "$TEXT" | grep -Eq 'CPU FAILED:|ERROR COUNT| ERRORS|CHECKSUM ERROR--|BUFFER MATH ERROR'; then
        echo 'FAIL: CPUTEST printed a failure message' >&2; printf '%s\n' "$TEXT" | tail -5 >&2; exit 1
    fi
    printf '%s\n' "$TEXT" | grep -qx 'CPU IS 8080/8085' || { echo 'FAIL: CPUTEST did not identify an 8080' >&2; exit 1; }
    last=$(printf '%s\n' "$TEXT" | grep -v '^$' | tail -1)
    [ "$last" = 'CPU TESTS OK' ] || { echo "FAIL: CPUTEST last line is '$last'" >&2; exit 1; }
    # Pinned transcript (oracle and RTL, both tops, measured on this branch).
    echo "1b7d48087614962822c682d82fda8ab807764c4d1843a14626cfe2fdb4f1e4ec  $CONSOLE" | sha256sum -c --quiet - \
        || { echo 'FAIL: CPUTEST transcript differs from the pinned transcript' >&2; exit 1; }
    echo 'CPUTEST console: CPU IS 8080/8085, CPU TESTS OK, transcript SHA-256 pinned'
    ;;
exm)
    # 8080EXM (Cringle/Bartholomew): 25 groups in this fixed order, each line
    # "<name>....  PASS! crc is:xxxxxxxx" or "... ERROR **** crc expected:... found:...",
    # then "Tests complete". Names are the strings stored in 8080EXM.COM.
    expected='dad <b,d,h,sp>
aluop nn
aluop <b,c,d,e,h,l,m,a>
<daa,cma,stc,cmc>
<inr,dcr> a
<inr,dcr> b
<inx,dcx> b
<inr,dcr> c
<inr,dcr> d
<inx,dcx> d
<inr,dcr> e
<inr,dcr> h
<inx,dcx> h
<inr,dcr> l
<inr,dcr> m
<inx,dcx> sp
lhld nnnn
shld nnnn
lxi <b,d,h,sp>,nnnn
ldax <b,d>
mvi <b,c,d,e,h,l,m,a>,nn
mov <bcdehla>,<bcdehla>
sta nnnn / lda nnnn
<rlc,rrc,ral,rar>
stax <b,d>'
    if printf '%s\n' "$TEXT" | grep -q 'ERROR \*\*\*\*'; then
        echo 'FAIL: 8080EXM reported a CRC mismatch' >&2; printf '%s\n' "$TEXT" | grep 'ERROR' >&2; exit 1
    fi
    got=$(printf '%s\n' "$TEXT" | grep -E '\.\.\.\.  PASS! crc is:[0-9a-fA-F]{8}$' | sed 's/\.\.*  PASS! crc is:.*$//')
    if [ "$got" != "$expected" ]; then
        echo 'FAIL: 8080EXM groups missing, duplicated or out of order; got:' >&2
        printf '%s\n' "$got" >&2; exit 1
    fi
    printf '%s\n' "$TEXT" | grep -qx 'Tests complete' || { echo 'FAIL: 8080EXM did not print Tests complete' >&2; exit 1; }
    echo '8080EXM console: 25 groups PASS! in order, Tests complete'
    ;;
*)
    echo "usage: $0 cputest|exm CONSOLE" >&2; exit 2 ;;
esac
