#!/bin/sh
set -eu
shared=$(dirname "$0")/../../_socket_pc
exec python3 "$shared/server.py" pentium --port "${PORT:-8586}" "$@"
