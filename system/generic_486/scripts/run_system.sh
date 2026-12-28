#!/bin/sh
set -eu
shared=$(dirname "$0")/../../_socket_pc
exec python3 "$shared/server.py" 486 --port "${PORT:-8486}" "$@"
