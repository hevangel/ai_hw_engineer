#!/bin/sh
# Build a FreeDOS 1.44 MB boot floppy for one trace scenario.
#   build_disk.sh <scenario> <out.img>
# Scenarios: dos (plain boot), himem (HIMEMX), jemm (HIMEMX + JEMM386:
# V86 mode and paging), dpmi (CWSDPMI + NASM, 32-bit protected mode),
# jemmdpmi (JEMM386 + CWSDPMI via VCPI), fpu (x87 test and Lua), debug (DRTEST and
# DEBUG.COM single-stepping), mf (exception 16, for the CPU-level-4 oracle).
# Needs mtools, nasm and the packages fetched by fetch_freedos.sh into $FD_DIR.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
sc=$1; out=$2
FD_DIR=${FD_DIR:-/opt/sw/freedos}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for z in kernel freecom himemx jemm cwsdpmi nasm debug mem lua gzip bz2 zip unzip; do
  [ -f "$FD_DIR/pkg/$z.zip" ] || continue
  mkdir -p "$tmp/$z"; unzip -q -o "$FD_DIR/pkg/$z.zip" -d "$tmp/$z"
done
cp "$FD_DIR/144m/x86BOOT.img" "$out"
# Keep the FreeDOS boot sector and KERNEL.SYS; replace the setup files.
mdel -i "$out" ::/setup.bat ::/fdauto.bat ::/fdconfig.sys
mdeltree -i "$out" ::/freedos
mcopy -i "$out" "$tmp/freecom/BIN/COMMAND.COM" ::/COMMAND.COM
nasm -f bin -o "$tmp/e9.com" "$here/../tools/e9.asm"
nasm -f bin -o "$tmp/shutdown.com" "$here/../tools/shutdown.asm"
mcopy -i "$out" "$tmp/e9.com" ::/E9.COM
mcopy -i "$out" "$tmp/shutdown.com" ::/SHUTDOWN.COM
cfg="$tmp/fdconfig.sys"; bat="$tmp/fdauto.bat"
printf 'FILES=20\r\nBUFFERS=10\r\nLASTDRIVE=E\r\n' > "$cfg"
printf '@ECHO OFF\r\nE9 boot: %s\r\n' "$sc" > "$bat"
case $sc in
  dos)
    printf 'VER\r\nE9 dir\r\nDIR\r\n' >> "$bat" ;;
  himem)
    mcopy -i "$out" "$tmp/himemx/BIN/HIMEMX.EXE" ::/HIMEMX.EXE
    mcopy -i "$out" "$tmp/mem/BIN/MEM.EXE" ::/MEM.EXE
    printf 'DEVICE=A:\\HIMEMX.EXE\r\n' >> "$cfg"
    printf 'MEM\r\n' >> "$bat" ;;
  jemm)
    mcopy -i "$out" "$tmp/himemx/BIN/HIMEMX.EXE" ::/HIMEMX.EXE
    mcopy -i "$out" "$tmp/jemm/BIN/JEMM386.EXE" ::/JEMM386.EXE
    mcopy -i "$out" "$tmp/mem/BIN/MEM.EXE" ::/MEM.EXE
    printf 'DEVICE=A:\\HIMEMX.EXE\r\nDEVICE=A:\\JEMM386.EXE NOVME\r\n' >> "$cfg"
    printf 'MEM\r\nE9 jemm: v86 dir\r\nDIR\r\n' >> "$bat" ;;
  dpmi|jemmdpmi)
    mcopy -i "$out" "$tmp/cwsdpmi/BIN/CWSDPMI.EXE" ::/CWSDPMI.EXE
    mcopy -i "$out" "$tmp/nasm/DEVEL/NASM/NASM.EXE" ::/NASM.EXE
    printf 'mov ax, 1234h\r\nint 21h\r\n' > "$tmp/t.asm"
    mcopy -i "$out" "$tmp/t.asm" ::/T.ASM
    if [ "$sc" = jemmdpmi ]; then
      mcopy -i "$out" "$tmp/himemx/BIN/HIMEMX.EXE" ::/HIMEMX.EXE
      mcopy -i "$out" "$tmp/jemm/BIN/JEMM386.EXE" ::/JEMM386.EXE
      printf 'DEVICE=A:\\HIMEMX.EXE\r\nDEVICE=A:\\JEMM386.EXE NOVME\r\n' >> "$cfg"
    fi
    printf 'NASM -v\r\nNASM -f bin -o T.BIN T.ASM\r\nDIR T.*\r\n' >> "$bat" ;;
  fpu)
    # x87: FPUTEST.COM (real mode) and Lua 5.4 (DJGPP, 32-bit protected
    # mode) under a resident CWSDPMI without a swap file.
    nasm -f bin -o "$tmp/fputest.com" "$here/../tools/fputest.asm"
    mcopy -i "$out" "$tmp/fputest.com" ::/FPUTEST.COM
    nasm -f bin -o "$tmp/fpuenv.com" "$here/../tools/fpuenv.asm"
    mcopy -i "$out" "$tmp/fpuenv.com" ::/FPUENV.COM
    mcopy -i "$out" "$tmp/cwsdpmi/BIN/CWSDPMI.EXE" ::/CWSDPMI.EXE
    mcopy -i "$out" "$tmp/lua/DEVEL/LUA/BIN/LUA.EXE" ::/LUA.EXE
    printf 'local x = 0\r\nfor i = 1, 300 do x = x + math.sin(i) * math.sqrt(i) / 3 + math.log(i) * math.exp(-i / 50) end\r\nprint(string.format("%%.17g %%.17g %%.17g", x, math.atan(1, 3), 2 ^ 0.5))\r\nprint(string.format("%%.3f", 1e300 * 1e10), 7 // 2, 7.5 %% 2, math.floor(-2.5), math.tointeger(3.0))\r\n' > "$tmp/t.lua"
    mcopy -i "$out" "$tmp/t.lua" ::/T.LUA
    printf 'FPUTEST\r\nFPUENV\r\nCWSDPMI -p -s-\r\nLUA T.LUA\r\n' >> "$bat" ;;
  debug)
    # Debug facilities: DRTEST.COM (DR0-DR2 breakpoints, TF, GD), PMDBG.COM
    # (the same in 32-bit protected mode with RF and the TSS T bit), V86DBG.COM
    # (the same at CPL 3 and in virtual-8086 mode), PMPATHS.COM (call gates
    # with parameter copy, conforming code, expand-down segments, a 286 TSS,
    # double fault) and
    # FreeDOS DEBUG single-stepping (T) and running (G) a small program.
    nasm -f bin -o "$tmp/drtest.com" "$here/../tools/drtest.asm"
    mcopy -i "$out" "$tmp/drtest.com" ::/DRTEST.COM
    nasm -f bin -o "$tmp/pmdbg.com" "$here/../tools/pmdbg.asm"
    mcopy -i "$out" "$tmp/pmdbg.com" ::/PMDBG.COM
    nasm -f bin -o "$tmp/v86dbg.com" "$here/../tools/v86dbg.asm"
    mcopy -i "$out" "$tmp/v86dbg.com" ::/V86DBG.COM
    nasm -f bin -o "$tmp/pmpaths.com" "$here/../tools/pmpaths.asm"
    mcopy -i "$out" "$tmp/pmpaths.com" ::/PMPATHS.COM
    mcopy -i "$out" "$tmp/debug/BIN/DEBUG.COM" ::/DEBUG.COM
    printf 'a\r\nmov ax,1234\r\ninc ax\r\nadd ax,ax\r\nshl ax,1\r\nmov cx,3\r\nnop\r\nloop 10e\r\nint 20\r\n\r\nt 6\r\ng\r\nq\r\n' > "$tmp/dbg.txt"
    mcopy -i "$out" "$tmp/dbg.txt" ::/DBG.TXT
    printf 'DRTEST\r\nPMDBG\r\nV86DBG\r\nPMPATHS\r\nDEBUG < DBG.TXT\r\n' >> "$bat" ;;
  cov)
    # Coverage-guided directed tests: PMCOV.COM (protected-mode and system
    # paths the coverage run left unreached) and FPUCOV.COM (x87 paths).
    nasm -f bin -o "$tmp/pmcov.com" "$here/../tools/pmcov.asm"
    mcopy -i "$out" "$tmp/pmcov.com" ::/PMCOV.COM
    nasm -f bin -o "$tmp/fpucov.com" "$here/../tools/fpucov.asm"
    mcopy -i "$out" "$tmp/fpucov.com" ::/FPUCOV.COM
    printf 'PMCOV\r\nFPUCOV\r\n' >> "$bat" ;;
  arc)
    # Compression round trips over a 40 KB text (this script's assembly
    # sources): GZIP (16-bit real mode), ZIP (PMODE/W extender, before any
    # DPMI host is resident), then under a resident CWSDPMI the DJGPP
    # programs GZIP386, BZIP2 and UNZIP.
    cat "$here"/../tools/pmcov.asm "$here"/../tools/fpucov.asm "$here"/../tools/pmpaths.asm > "$tmp/t.txt"
    mcopy -i "$out" "$tmp/t.txt" ::/T.TXT
    mcopy -i "$out" "$tmp/gzip/BIN/GZIP.EXE" ::/GZIP.EXE
    mcopy -i "$out" "$tmp/gzip/BIN/GZIP386.EXE" ::/GZIP386.EXE
    mcopy -i "$out" "$tmp/bz2/BIN/BZIP2.EXE" ::/BZIP2.EXE
    mcopy -i "$out" "$tmp/zip/BIN/ZIP.EXE" ::/ZIP.EXE
    mcopy -i "$out" "$tmp/unzip/BIN/UNZIP.EXE" ::/UNZIP.EXE
    mcopy -i "$out" "$tmp/cwsdpmi/BIN/CWSDPMI.EXE" ::/CWSDPMI.EXE
    printf 'GZIP -9 -c T.TXT > T1.GZ\r\nGZIP -d -c T1.GZ > T1.TXT\r\nZIP -9 T.ZIP T.TXT\r\nCWSDPMI -p -s-\r\nGZIP386 -9 -c T.TXT > T2.GZ\r\nBZIP2 -c T.TXT > T.BZ\r\nBZIP2 -d -c T.BZ > T3.TXT\r\nUNZIP -p T.ZIP > T4.TXT\r\nDIR\r\n' >> "$bat" ;;
  mf)
    # Exception 16: MFTEST.COM, traced on Bochs at CPU level 4 (CR0.NE = 1)
    # and run on the 386 with ERROR# wired to the 80387.
    nasm -f bin -o "$tmp/mftest.com" "$here/../tools/mftest.asm"
    mcopy -i "$out" "$tmp/mftest.com" ::/MFTEST.COM
    printf 'MFTEST\r\n' >> "$bat" ;;
  *) echo "unknown scenario $sc" >&2; exit 2 ;;
esac
printf 'SHELL=A:\\COMMAND.COM A:\\ /E:512 /P=A:\\FDAUTO.BAT\r\n' >> "$cfg"
printf 'E9 done: %s\r\nSHUTDOWN\r\n' "$sc" >> "$bat"
mcopy -i "$out" "$cfg" ::/FDCONFIG.SYS
mcopy -i "$out" "$bat" ::/FDAUTO.BAT
mdir -i "$out" ::/
