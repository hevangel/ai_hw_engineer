#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
exec python3 system/_shared/early/test_panel.py manchester_transistor "$@"
