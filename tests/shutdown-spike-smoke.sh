#!/bin/sh
# shutdown-spike-smoke.sh — off-DRM check that the L1 shutdown helper paints via vt.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TOOL="$ROOT/tools/bootsplash-shutdown.sh"
DAEMON="$ROOT/src/bootsplashd/bootsplashd"
CLIENT="$ROOT/src/client/bootsplash-client"
WORKDIR=$(mktemp -d /tmp/bootsplash-shutdown.XXXXXX)
FIFO="$WORKDIR/f.fifo"
LOG="$WORKDIR/log"
CONSOLE="$WORKDIR/console"

cleanup() {
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	[ -f "$LOG" ] && cat "$LOG" >&2 || true
	exit 1
}

[ -x "$TOOL" ] || fail "missing $TOOL"
[ -x "$DAEMON" ] || fail "missing $DAEMON"
[ -x "$CLIENT" ] || fail "missing $CLIENT"

: >"$CONSOLE"
: >"$LOG"

BOOTSPLASH_SHUTDOWN_PIDFILE="$WORKDIR/pid"
export BOOTSPLASH_SHUTDOWN_PIDFILE

"$TOOL" -f "$FIFO" -b vt -l "$LOG" -o "$CONSOLE" -c "$CLIENT" -d "$DAEMON" \
	-w 1 -m "Shutting down..." || fail "tool exited non-zero"

# Allow background hold + agent to run briefly.
i=0
while [ "$i" -lt 40 ]; do
	grep -q 'shutdown start backend=vt' "$LOG" 2>/dev/null && break
	i=$((i + 1))
	sleep 0.05
done
grep -q 'shutdown start backend=vt' "$LOG" || fail "missing shutdown start breadcrumb"

# Wait for hold done (1s + margin)
i=0
while [ "$i" -lt 60 ]; do
	grep -q 'shutdown hold done' "$LOG" 2>/dev/null && break
	i=$((i + 1))
	sleep 0.05
done
grep -q 'shutdown hold done' "$LOG" || fail "missing hold done"

echo "PASS: shutdown-spike-smoke"
exit 0
