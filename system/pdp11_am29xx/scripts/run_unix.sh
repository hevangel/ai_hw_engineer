#!/bin/sh
# First Edition UNIX (1972 restoration) and its C compiler on the RTL.
#
# The disk images are the TUHS unix-jun72 restoration (images-20080625: RF11
# root, RK05 /usr, the m792low boot ROM). They are not stored in this
# repository; the archive is fetched once into work/ext/unix_v1 and checked
# against its SHA-256. Every run starts from fresh copies of the disks.
#
# 1. Boot lockstep (scripts/unix_lockstep.py): the boot ROM, the kernel
#    load from the RF11, UNIX start-up, init and the login prompt are
#    compared with SIMH instruction by instruction, with the RTL's line
#    clock ticked where SIMH's interrupts arrived.
# 2. Session (tests/unix_cc.script): log in as root, type the C runtime
#    start-off crt0.s into ed, assemble it into /usr/lib/crt0.o, type a C
#    program, compile it with cc and run it. The same script drives SIMH
#    through a pseudo-terminal (scripts/pty_drive.py). Both consoles must
#    print "hello, world" and the same transcript.
# 3. Terminals (tests/unix_dc11_console.script, tests/unix_dc11_line.script):
#    once UNIX is up a terminal dials in on DC11 line 0, logs in, writes to
#    the console, gets an answer back from the console's user, lists /bin
#    and logs out; init answers with a fresh login. SIMH's line is a TCP
#    socket; the RTL's is the bench's line port. Both terminals' transcripts
#    must match SIMH's.
# 4. DECtape (tests/unix_tap.script): tap writes two files to a blank tape
#    on TC11 unit 0, lists it and extracts one back. SIMH is told to quit
#    at the end so it writes the tape back; the transcripts and the tape
#    images must match.
#
# Usage: sh scripts/run_unix.sh     (needs SIMH_PDP11)
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
URL=https://www.tuhs.org/Archive/Distributions/Research/Dennis_v1/images-20080625.tgz
SHA=af9db728b08a9128dbbb154b0752e100e2e6403e486da7002916acaebbb8d58e
EXT=$SYSTEM/work/ext/unix_v1
W=$SYSTEM/work/unix
SIMH=${SIMH_PDP11:-pdp11}
mkdir -p "$EXT" "$W"
if [ ! -s "$EXT/images.tgz" ]; then
  curl -sSf --retry 4 --retry-all-errors "$URL" -o "$EXT/images.tgz.part"
  mv "$EXT/images.tgz.part" "$EXT/images.tgz"
fi
echo "$SHA  $EXT/images.tgz" | sha256sum -c --quiet
tar xzf "$EXT/images.tgz" -C "$EXT"
IMG=$EXT/images-20080625
[ -x "$SYSTEM/work/obj/Vpdp11_am29xx" ] || sh "$SYSTEM/scripts/build_sim.sh"

# 1. Boot lockstep.
python3 "$SYSTEM/scripts/unix_lockstep.py" "$IMG" "$W/lock" | tee "$W/lock.log"
grep -q "^PASS" "$W/lock.log"

# 2. The C session on both machines.
for d in rtl simh rtl_dc simh_dc rtl_tc simh_tc; do
  mkdir -p "$W/$d"
  cp "$IMG/rf0.dsk" "$IMG/rk0.dsk" "$W/$d/"
done
python3 -I "$SYSTEM/scripts/abs2img.py" "$IMG/m792low.load" "$W/boot.img"
echo "start 073700" >> "$W/boot.img"
cat > "$W/simh/boot.ini" <<EOS
set cpu 11/20
set cpu 32K
set rk0 enabled
att rk0 rk0.dsk
set rf 2p
set rf enabled
att rf rf0.dsk
set ke enabled
set dci enabled
set dci lines=8
set hk disabled
set tm disabled
set rx disabled
set rl disabled
set tq disabled
load $IMG/m792low.load
dep system sr 173700
go 73700
EOS
(cd "$W/simh" && python3 "$SYSTEM/scripts/pty_drive.py" "$SYSTEM/tests/unix_cc.script" \
    simh.tty -- "$SIMH" boot.ini) &
psimh=$!
# Typing at 200,000 microcycles a key, the line clock every 100,000.
(cd "$W/rtl" && "$SYSTEM/work/obj/Vpdp11_am29xx" --image "$W/boot.img" --sw 173700 \
    --memk 32 --rf rf0.dsk --rf-platters 2 --rk rk0.dsk --script "$SYSTEM/tests/unix_cc.script" \
    --tick-every 100000 --kbd-every 200000 --tty rtl.tty --max-micro 4000000000 > rtl.out)
wait $psimh
cat "$W/rtl/rtl.out"
python3 - "$W/simh/simh.tty" "$W/rtl/rtl.tty" <<'EOP'
import sys
def session(p):
    t = open(p, 'rb').read().decode('latin-1').replace('\r', '')
    i = t.find(':login:')
    return t[i:].rstrip() if i >= 0 else ''
s, r = session(sys.argv[1]), session(sys.argv[2])
ok = s != '' and s == r and '\nhello, world\n' in r
if not ok:
    import difflib
    sys.stdout.writelines(difflib.unified_diff(s.splitlines(True), r.splitlines(True), 'simh', 'rtl'))
print(('PASS' if ok else 'FAIL') + ' UNIX C session: transcripts identical (%d lines), a.out printed "hello, world"' % r.count('\n'))
sys.exit(0 if ok else 1)
EOP

# 3. A terminal on DC11 line 0 next to the console. SIMH listens for it on a
# local TCP port (raw, no telnet) and prints 7 bits ("set dco 7b", as the
# restoration's configuration does).
PORT=${DC11_PORT:-$((20000 + $$ % 20000))}
sed -e "s/^set dci lines=8$/set dci lines=8\nset dco 7b\natt dci $PORT;notelnet/" \
    "$W/simh/boot.ini" > "$W/simh_dc/boot.ini"
(cd "$W/simh_dc" && python3 "$SYSTEM/scripts/pty_drive.py" "$SYSTEM/tests/unix_dc11_console.script" \
    con.tty --line "$PORT" "$SYSTEM/tests/unix_dc11_line.script" line0.tty -- "$SIMH" boot.ini) &
psimh=$!
(cd "$W/rtl_dc" && "$SYSTEM/work/obj/Vpdp11_am29xx" --image "$W/boot.img" --sw 173700 \
    --memk 32 --rf rf0.dsk --rf-platters 2 --rk rk0.dsk \
    --script "$SYSTEM/tests/unix_dc11_console.script" \
    --line 0 "$SYSTEM/tests/unix_dc11_line.script" line0.tty \
    --tick-every 100000 --kbd-every 200000 --tty con.tty --max-micro 4000000000 > rtl.out)
wait $psimh
cat "$W/rtl_dc/rtl.out"
python3 - "$W/simh_dc" "$W/rtl_dc" <<'EOP'
import re, sys
def session(p):
    # From the first login prompt on; CR and fill/control characters other
    # than NL and TAB dropped (SIMH prints ESC and ^F fills on the line).
    t = open(p, 'rb').read().decode('latin-1')
    t = re.sub(r'[\x00-\x08\x0b-\x1f\x7f]', '', t)
    i = t.find(':login:')
    return t[i:].rstrip() if i >= 0 else ''
ok = True
for f, want in (('con.tty', 'hello, console \n'), ('line0.tty', 'hello, line \n')):
    s, r = session(sys.argv[1] + '/' + f), session(sys.argv[2] + '/' + f)
    good = s != '' and s == r and want in r and (f == 'con.tty' or r.endswith(':login:'))
    if not good:
        import difflib
        sys.stdout.writelines(difflib.unified_diff(s.splitlines(True), r.splitlines(True), 'simh/' + f, 'rtl/' + f))
    print(('PASS' if good else 'FAIL') + ' UNIX DC11 terminal: %s identical (%d lines)' % (f, r.count('\n')))
    ok = ok and good
sys.exit(0 if ok else 1)
EOP

# 4. DECtape.
: > "$W/simh_tc/tape.dt"
: > "$W/rtl_tc/tape.dt"
sed 's/^set ke enabled$/set ke enabled\nset tc enabled\natt tc0 tape.dt/' \
    "$W/simh/boot.ini" > "$W/simh_tc/boot.ini"
(cd "$W/simh_tc" && python3 "$SYSTEM/scripts/pty_drive.py" --quit "$SYSTEM/tests/unix_tap.script" \
    simh.tty -- "$SIMH" boot.ini) &
psimh=$!
(cd "$W/rtl_tc" && "$SYSTEM/work/obj/Vpdp11_am29xx" --image "$W/boot.img" --sw 173700 \
    --memk 32 --rf rf0.dsk --rf-platters 2 --rk rk0.dsk --dt 0 tape.dt \
    --script "$SYSTEM/tests/unix_tap.script" \
    --tick-every 100000 --kbd-every 200000 --tty rtl.tty --max-micro 4000000000 > rtl.out)
wait $psimh
cat "$W/rtl_tc/rtl.out"
python3 - "$W/simh_tc" "$W/rtl_tc" <<'EOP'
import sys
def session(p):
    t = open(p, 'rb').read().decode('latin-1').replace('\r', '')
    i = t.find(':login:')
    return t[i:].rstrip() if i >= 0 else ''
s, r = session(sys.argv[1] + '/simh.tty'), session(sys.argv[2] + '/rtl.tty')
st, rt = open(sys.argv[1] + '/tape.dt', 'rb').read(), open(sys.argv[2] + '/tape.dt', 'rb').read()
ok = s != '' and s == r and '/tmp/pw\n/bin/ls\n' in r and 'root::0:/:' in r
if not ok:
    import difflib
    sys.stdout.writelines(difflib.unified_diff(s.splitlines(True), r.splitlines(True), 'simh', 'rtl'))
tape = st == rt and len(rt) > 0
print(('PASS' if ok else 'FAIL') + ' UNIX DECtape: transcripts identical (%d lines), tap wrote, listed and extracted' % r.count('\n'))
print(('PASS' if tape else 'FAIL') + ' UNIX DECtape: tape images identical (%d blocks)' % (len(rt) // 512))
sys.exit(0 if ok and tape else 1)
EOP
