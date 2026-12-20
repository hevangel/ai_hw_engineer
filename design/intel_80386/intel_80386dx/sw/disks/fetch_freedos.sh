#!/bin/sh
# Fetch the pinned FreeDOS 1.3 inputs used by build_disk.sh into $FD_DIR
# (default /opt/sw/freedos) and check their SHA-256 sums. All are GPL or
# similarly free software from the official FreeDOS repository on ibiblio.
set -eu
FD_DIR=${FD_DIR:-/opt/sw/freedos}
B=https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files
mkdir -p "$FD_DIR/pkg"
cd "$FD_DIR"
[ -f FD13-FloppyEdition.zip ] || curl -sSfLO "$B/distributions/1.3/official/FD13-FloppyEdition.zip"
[ -d 144m ] || unzip -q FD13-FloppyEdition.zip
for p in base/kernel base/freecom base/himemx base/jemm base/mem base/debug util/cwsdpmi devel/nasm archiver/gzip archiver/bz2 archiver/zip archiver/unzip; do
  f=pkg/$(basename $p).zip
  [ -f "$f" ] || curl -sSfL -o "$f" "$B/repositories/1.3/$p.zip"
done
sha256sum -c <<'SUMS'
75a4e11a7fce6f124e20927b3022b4b715a2a3f7324c5f5bfea42d90d80eb072  FD13-FloppyEdition.zip
0bc98f44f85df84d594de8d730f3c2572b50725cbae0b533e247539a40dc1ecc  pkg/cwsdpmi.zip
ea5f187e25fdc1b21c9fb51c793b2d4e698ef92493eb269fbefb68e3af026a80  pkg/debug.zip
25fef0309e94e87b88b634452b780bd2821fb6d94b0d0e149ad97633ea7d6be7  pkg/freecom.zip
ace5462192e2ad47a52bb118a73fdef6914043aa3c9f6cb322334d96715d77a0  pkg/himemx.zip
ee1993dbbc736041f802370e8a15220304f03b522765827d65e937e285e4e341  pkg/jemm.zip
1efdba830a473891bf4c5c81e1858d86c247a0c2a03f00d69b5f40969c442905  pkg/kernel.zip
4090eb3b08a283cf3fc974c72ab6eb5105bf2b5f27e6bd8dfe6682bd0c3605d1  pkg/mem.zip
7332f113a56c83b4870c3a80d89ad596e25bab491463be4675a587f9993a4ff2  pkg/nasm.zip
d9e130bb1dd9276955b51cc20214bcb8060e8414c927350b97a15cdb7e2e9d05  pkg/gzip.zip
1b4363c16b4ef5ecde84d3ffa575edb2032c89e7b3001979a851228d6d59469f  pkg/bz2.zip
3beca581994900917471ea36a4049974ba1f9edee9c30bf03111d7ee5f1ed154  pkg/zip.zip
2e22a2a9d4f9b44737d907fb77740e01bd3acc82ec18a4c4b3070eb3192a05fe  pkg/unzip.zip
SUMS
