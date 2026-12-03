#!/bin/sh
# client-timeout-smoke.sh — bootsplash-client must not block forever on a FIFO
# with no reader (Test #6 regression).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
CLIENT="$ROOT/src/client/bootsplash-client"
WORKDIR=$(mktemp -d /tmp/bootsplash-client-to.XXXXXX)
FIFO="$WORKDIR/f.fifo"

cleanup() {
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -x "$CLIENT" ] || fail "missing bootsplash-client"

mkfifo -m 0600 "$FIFO"

# No reader. Client must time out quickly.
BOOTSPLASH_CLIENT_TIMEOUT_MS=500
export BOOTSPLASH_CLIENT_TIMEOUT_MS
start=$(date +%s)
set +e
"$CLIENT" -f "$FIFO" MSG "should-timeout" >/dev/null 2>&1
rc=$?
set -e
end=$(date +%s)
elapsed=$((end - start))

[ "$rc" -ne 0 ] || fail "client succeeded without a reader"
[ "$elapsed" -le 3 ] || fail "client took too long (${elapsed}s)"

echo "PASS: client-timeout-smoke (${elapsed}s, rc=$rc)"
exit 0
