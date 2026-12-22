#!/usr/bin/env bash
set -eu

waveform=$1
port=$2
format=$3
token="eda-audit-token-$port"
endpoint="http://127.0.0.1:$port"
server_log="surver-$port.log"

test -s "$waveform"
surver --port "$port" --token "$token" "$waveform" >"$server_log" 2>&1 &
server_pid=$!
cleanup() {
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
    cat "$server_log"
}
trap cleanup EXIT

status=$(curl --fail --silent --show-error --max-time 5 --retry 8 --retry-connrefused \
    --retry-max-time 12 "$endpoint/$token/get_status")
kill -0 "$server_pid"
echo "$status"
case "$status" in
    *\"format\":\""$format"\"*) ;;
    *) exit 1 ;;
esac
case "$status" in
    *"${waveform##*/}"*) ;;
    *) exit 1 ;;
esac

if [ "${4-}" = check-token ]; then
    rejected=$(curl --silent --show-error --max-time 5 --output /dev/null --write-out '%{http_code}' \
        "$endpoint/wrong-token-12/get_status")
    test "$rejected" = 404
fi
