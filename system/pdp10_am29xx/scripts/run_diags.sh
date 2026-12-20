#!/bin/sh
# DEC's KA10 processor diagnostics (MAINDEC-10-DAKxx) on the RTL.
#
# The assembled listings (.SEQ) come from the KLAD pack at
# pdp-10.trailing-edge.com; they are DEC software and are not stored in
# this repository. Each is fetched once into work/ext/klad, its words are
# extracted with scripts/lst10img.py, and the program runs on the RTL.
#
# Stand-alone basic instruction diagnostics DAKAA-DAKAH: started at 30000
# with MONTEN set (as if loaded by DIAMON) and three iterations, so the
# program ends through RETURN, which is pointed at a HALT at 27000. Any
# error halts at the failing test instead. DAKAA-DAKAG are also compared
# with SIMH instruction by instruction. DAKAH needs a line clock and less
# than 256K of memory (it checks the non-existent-memory flag), so it runs
# with 128K words and host clock ticks, on the RTL only (SIMH's clock runs
# from wall time, A4).
#
# DAKAI-DAKDB need the DECsystem-10 Subroutine Program (SUBRTN) resident;
# its listing is loaded first and the diagnostic over it. They run
# stand-alone (forever) for DIAG_MICRO microcycles; each must count at
# least two passes and print nothing after its banner, since errors are
# reported on the teletype. DAKBD stops during the Subroutine Program's
# memory sizing with "NON-EX MEMORY" on SIMH and on the RTL alike; its
# teletype output must equal SIMH's.
#
# Usage: sh scripts/run_diags.sh            (internally: run_diags.sh --sub NAME)
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
URL=https://pdp-10.trailing-edge.com/klad_sources/01/klad.sources
EXT=$SYSTEM/work/ext/klad
W=$SYSTEM/work/diag
SIM=$SYSTEM/work/obj/Vpdp10_am29xx
MICRO=${DIAG_MICRO:-30000000}
SUBS="dakai dakaj dakak dakal dakam dakba dakbb dakbc dakbd dakca dakcb dakda dakdb"

if [ "${1:-}" = "--sub" ]; then   # one Subroutine Program run (parallel worker)
  n=$2; mem=""
  [ $n = dakbd ] && mem="--memk 128"
  cat "$EXT/subrtn_exec.seq" "$EXT/$n.seq" > "$W/$n.combo"
  python3 -I "$SYSTEM/scripts/lst10img.py" "$W/$n.combo" "$W/${n}_s.img" --start 30000 > /dev/null
  # shellcheck disable=SC2086
  "$SIM" --image "$W/${n}_s.img" $mem --tick-every 16667 --max-micro "$MICRO" \
      --tty "$W/${n}_s.tty" --memout "$W/${n}_s.mem" > "$W/${n}_s.out"
  tr -d '\000\r\177' < "$W/${n}_s.tty" | sed -e 's/ *$//' -e '/^$/d' > "$W/${n}_s.txt"
  exit 0
fi

mkdir -p "$EXT" "$W"
[ -x "$SIM" ] || sh "$SYSTEM/scripts/build_sim.sh"

fetch() {  # fetch NAME: the listing as plain text in $EXT/NAME.seq
  [ -s "$EXT/$1.seq" ] && return 0
  curl -sf "$URL/$1.seq.html" -o "$EXT/$1.seq.html"
  python3 -I -c '
import html, re, sys
t = open(sys.argv[1], encoding="latin-1").read()
t = html.unescape(re.sub(r"<[^>]*>", "", t))
open(sys.argv[2], "w", encoding="latin-1").write(t)' "$EXT/$1.seq.html" "$EXT/$1.seq"
  rm -f "$EXT/$1.seq.html"
}

fail=0
for n in subrtn dakaa dakab dakac dakad dakae dakaf dakag dakah $SUBS; do fetch $n; done
# The SUBRTN listing holds SUBRTN (exec) and then SUBUSR (user mode).
sed '/^ *1	.*;\*MAINDEC-10-DDQDA (SUBUSR)/,$d' "$EXT/subrtn.seq" > "$EXT/subrtn_exec.seq"

# --- stand-alone basic diagnostics
for n in dakaa dakab dakac dakad dakae dakaf dakag dakah; do
  python3 -I "$SYSTEM/scripts/lst10img.py" "$EXT/$n.seq" "$W/$n.img" --start 30000 \
      --set 27000=254200000000 --set 30012=27000 --set 30024=3 \
      --set 30044=777777777777 > /dev/null
  opts=""
  [ $n = dakah ] && opts="--memk 128 --tick-every 16667"
  # shellcheck disable=SC2086
  r=$("$SIM" --image "$W/$n.img" $opts --max-micro 2000000 --memout "$W/$n.mem" | tail -1)
  passes=$(( 0$(sed -n 's/^030047 0*//p' "$W/$n.mem") ))
  verdict=FAIL; extra=""
  case "$r" in "HALT pc=000000 "*) [ "$passes" -eq 3 ] && verdict=PASS ;; esac
  if [ $n != dakah ] && [ $verdict = PASS ]; then
    if python3 "$SYSTEM/scripts/oracle.py" "$W/$n.img" --max 20000 --quiet | grep -q '^PASS'; then
      extra=", identical to SIMH"
    else
      verdict=FAIL; extra=", differs from SIMH"
    fi
  fi
  echo "$verdict $n: $passes passes$extra ($r)"
  [ $verdict = PASS ] || fail=1
done

# --- diagnostics that run under the Subroutine Program, four at a time
printf '%s\n' $SUBS | xargs -P 4 -n 1 sh "$0" --sub
for n in $SUBS; do
  [ $n = dakbd ] && continue
  passes=$(( 0$(sed -n 's/^030047 0*//p' "$W/${n}_s.mem") ))
  after=$(sed '1,/^SWITCHES = /d' "$W/${n}_s.txt")
  if [ "$passes" -ge 2 ] && grep -q '^SWITCHES = ' "$W/${n}_s.txt" && [ -z "$after" ]; then
    echo "PASS $n: $passes passes, no error reports ($(head -1 "$W/${n}_s.txt"))"
  else
    echo "FAIL $n: $passes passes"; sed 's/^/    /' "$W/${n}_s.txt" | head -12; fail=1
  fi
done

# --- DAKBD: the same teletype output as SIMH.
python3 - "$SYSTEM/scripts" "$W/dakbd_s.img" "$W/dakbd_simh.txt" <<'EOF'
import subprocess, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import oracle
words, start = oracle.load_image(sys.argv[2])
cmd = Path(sys.argv[3]).with_suffix(".cmd")
cmd.write_text("\n".join(["set cpu 128K", "dep 0-377777 0"]
                         + [f"dep {a:o} {words[a]:o}" for a in sorted(words)]
                         + [f"dep pc {start:o}", "step 3000000", "quit"]) + "\n")
out = subprocess.run([oracle.SIMH, str(cmd)], capture_output=True, text=True,
                     stdin=subprocess.DEVNULL).stdout
lines = [l.rstrip() for l in out.replace("\r", "").splitlines()]
# Keep the program's own output: from the banner to SIMH's halt message.
first = next(i for i, l in enumerate(lines) if "DAKBD" in l)
last = next(i for i, l in enumerate(lines) if l.startswith("HALT instruction"))
Path(sys.argv[3]).write_text("".join(l + "\n" for l in lines[first:last] if l))
EOF
if cmp -s "$W/dakbd_s.txt" "$W/dakbd_simh.txt" && grep -q "NON-EX MEMORY" "$W/dakbd_s.txt"; then
  echo "PASS dakbd: stops in memory sizing (NON-EX MEMORY) exactly as SIMH, $(wc -l < "$W/dakbd_s.txt") lines identical"
else
  echo "FAIL dakbd: teletype output differs from SIMH"; diff "$W/dakbd_s.txt" "$W/dakbd_simh.txt" | head; fail=1
fi
[ $fail = 0 ] && echo "diagnostics complete"
exit $fail
