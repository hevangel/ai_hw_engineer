#!/bin/sh
# Build a FreeDOS 1.44 MB boot floppy for one trace scenario.
#   build_disk.sh <scenario> <out.img>
# Scenarios: dos (plain boot), himem (HIMEMX), jemm (HIMEMX + JEMM386:
# V86 mode and paging), dpmi (CWSDPMI + NASM, 32-bit protected mode),
# jemmdpmi (JEMM386 + CWSDPMI via VCPI).
# Needs mtools, nasm and the packages fetched by fetch_freedos.sh into $FD_DIR.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
sc=$1; out=$2
FD_DIR=${FD_DIR:-/opt/sw/freedos}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for z in kernel freecom himemx jemm cwsdpmi nasm debug mem; do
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
  *) echo "unknown scenario $sc" >&2; exit 2 ;;
esac
printf 'SHELL=A:\\COMMAND.COM A:\\ /E:512 /P=A:\\FDAUTO.BAT\r\n' >> "$cfg"
printf 'E9 done: %s\r\nSHUTDOWN\r\n' "$sc" >> "$bat"
mcopy -i "$out" "$cfg" ::/FDCONFIG.SYS
mcopy -i "$out" "$bat" ::/FDAUTO.BAT
mdir -i "$out" ::/
