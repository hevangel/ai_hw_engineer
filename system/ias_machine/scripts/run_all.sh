#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
python3 system/ias_machine/tb/orders.py
exec python3 system/_shared/early/test_panel.py ias_machine "$@"
