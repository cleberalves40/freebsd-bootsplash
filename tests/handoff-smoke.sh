#!/bin/sh
# handoff-smoke.sh — PR-6a quit helper + m_done sync wiring (no KMS).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
WORKDIR=$(mktemp -d /tmp/bootsplash-handoff.XXXXXX)
FIFO="$WORKDIR/f.fifo"
LOG="$WORKDIR/log"
PIDFILE="$WORKDIR/agent.pid"
CLIENT="$ROOT/src/client/bootsplash-client"
QUIT="$ROOT/tools/bootsplash-quit.sh"
SINK="$ROOT/tools/fifo-log-sink.sh"

cleanup() {
	if [ -n "${SPID:-}" ]; then
		kill "$SPID" 2>/dev/null || true
		wait "$SPID" 2>/dev/null || true
	fi
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -x "$QUIT" ] || fail "missing bootsplash-quit.sh"
[ -x "$CLIENT" ] || fail "missing bootsplash-client"
[ -x "$SINK" ] || fail "missing fifo-log-sink.sh"
grep -q 'bootsplash_quit' "$ROOT/rc.d/bootsplash_m_done" || fail "m_done missing quit helper"
grep -q 'bootsplash_quit_wait_ms' "$ROOT/rc.d/bootsplash_m_done" || fail "m_done missing wait"
grep -q 'drm_released' "$ROOT/src/bootsplashd/bootsplashd-drm.c" || fail "DRM missing drm_released log"

echo "smoke: workdir=$WORKDIR"
mkfifo -m 0600 "$FIFO"
"$SINK" -f "$FIFO" -o "$LOG" &
SPID=$!
echo "$SPID" >"$PIDFILE"
i=0
while [ "$i" -lt 50 ]; do
	kill -0 "$SPID" 2>/dev/null || break
	i=$((i + 1))
	sleep 0.05
done

# Quit should deliver QUIT; wait returns once sink (stand-in agent) exits.
"$QUIT" -f "$FIFO" -c "$CLIENT" -p "$PIDFILE" -w 2000
wait "$SPID" || true
SPID=""

grep -q 'RX QUIT' "$LOG" || fail "quit helper did not emit QUIT"

# Missing FIFO must still exit 0
"$QUIT" -f "$WORKDIR/no.fifo" -c "$CLIENT" -p "$WORKDIR/no.pid" -w 0

echo "PASS: handoff-smoke"
exit 0
