#!/bin/sh
# protocol-smoke.sh — off-DRM smoke: sink + client + fake-progress.
# No reboot, no DRM, no rc.d. See docs/PROTOCOL.md and docs/TEST-PLAN.md.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
CLIENT="$ROOT/src/client/bootsplash-client"
SINK="$ROOT/tools/fifo-log-sink.sh"
FAKE="$ROOT/tools/fake-progress.sh"

WORKDIR=$(mktemp -d /tmp/bootsplash-smoke.XXXXXX)
FIFO="$WORKDIR/bootsplash.fifo"
LOG="$WORKDIR/sink.log"
SINK_PID=""

cleanup() {
	if [ -n "$SINK_PID" ] && kill -0 "$SINK_PID" 2>/dev/null; then
		kill "$SINK_PID" 2>/dev/null || true
		wait "$SINK_PID" 2>/dev/null || true
	fi
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	if [ -f "$LOG" ]; then
		echo "---- sink log ----" >&2
		cat "$LOG" >&2 || true
	fi
	exit 1
}

[ -x "$CLIENT" ] || fail "missing client: $CLIENT"
[ -x "$SINK" ] || fail "missing sink: $SINK"
[ -x "$FAKE" ] || fail "missing fake-progress: $FAKE"

echo "smoke: workdir=$WORKDIR"

# Start log sink first (creates FIFO, RDWR open).
"$SINK" -f "$FIFO" -o "$LOG" &
SINK_PID=$!

# Give sink a moment to create/open FIFO
i=0
while [ "$i" -lt 50 ]; do
	if [ -p "$FIFO" ] && [ -f "$LOG" ]; then
		break
	fi
	i=$((i + 1))
	sleep 0.1
done
[ -p "$FIFO" ] || fail "FIFO not created"

# Direct client round-trip before fake-progress
"$CLIENT" -f "$FIFO" MSG "smoke direct"
"$CLIENT" -f "$FIFO" PROGRESS 5
"$CLIENT" -f "$FIFO" PING

# Simulated boot progress (ends with QUIT → sink exits)
"$FAKE" -f "$FIFO" -t 20 -s 0 -c "$CLIENT"

# Wait for sink to exit after QUIT
i=0
while [ "$i" -lt 50 ]; do
	if ! kill -0 "$SINK_PID" 2>/dev/null; then
		break
	fi
	i=$((i + 1))
	sleep 0.1
done

if kill -0 "$SINK_PID" 2>/dev/null; then
	fail "sink still running after QUIT"
fi
wait "$SINK_PID" || true
SINK_PID=""

[ -f "$LOG" ] || fail "no sink log"

# Assertions on log content
grep -q 'RX MSG smoke direct' "$LOG" || fail "missing direct MSG"
grep -q 'RX PROGRESS 5' "$LOG" || fail "missing direct PROGRESS"
grep -q 'RX PING' "$LOG" || fail "missing PING"
grep -q 'RX MSG fake-progress start' "$LOG" || fail "missing fake-progress start"
grep -q 'RX PROGRESS 100' "$LOG" || fail "missing PROGRESS 100"
grep -q 'RX QUIT' "$LOG" || fail "missing QUIT"
grep -q 'SINK exit reason=QUIT' "$LOG" || fail "sink did not exit on QUIT"

# Reject bad PROGRESS via client
if "$CLIENT" -f "$FIFO" PROGRESS 999 2>/dev/null; then
	fail "client accepted PROGRESS 999 (FIFO may be gone — expected)"
fi
# FIFO may already be gone; validate validation without FIFO using a fresh one
BADDIR=$(mktemp -d /tmp/bootsplash-bad.XXXXXX)
BADFIFO="$BADDIR/f.fifo"
mkfifo -m 0600 "$BADFIFO"
"$SINK" -f "$BADFIFO" -o "$BADDIR/log" &
BADPID=$!
i=0
while [ "$i" -lt 50 ]; do
	[ -p "$BADFIFO" ] && break
	i=$((i + 1))
	sleep 0.1
done
if "$CLIENT" -f "$BADFIFO" PROGRESS 101 2>/dev/null; then
	kill "$BADPID" 2>/dev/null || true
	rm -rf "$BADDIR"
	fail "client accepted PROGRESS 101"
fi
"$CLIENT" -f "$BADFIFO" QUIT 2>/dev/null || true
wait "$BADPID" 2>/dev/null || true
rm -rf "$BADDIR"

echo "PASS: protocol-smoke (FIFO + client + fake-progress + log sink)"
exit 0
