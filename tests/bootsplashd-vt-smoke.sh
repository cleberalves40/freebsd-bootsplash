#!/bin/sh
# bootsplashd-vt-smoke.sh — agent vt-texto + fake-progress without rc.d/reboot.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
DAEMON="$ROOT/src/bootsplashd/bootsplashd-vt"
if [ ! -x "$DAEMON" ]; then
	DAEMON="$ROOT/src/bootsplashd/bootsplashd"
fi

CLIENT="$ROOT/src/client/bootsplash-client"
FAKE="$ROOT/tools/fake-progress.sh"

WORKDIR=$(mktemp -d /tmp/bootsplashd-vt.XXXXXX)
FIFO="$WORKDIR/bootsplash.fifo"
CONSOLE="$WORKDIR/console.out"
LOG="$WORKDIR/agent.log"
DPID=""

cleanup() {
	if [ -n "$DPID" ] && kill -0 "$DPID" 2>/dev/null; then
		"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
		sleep 0.1
		kill "$DPID" 2>/dev/null || true
		wait "$DPID" 2>/dev/null || true
	fi
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	echo "---- console ----" >&2
	cat "$CONSOLE" 2>/dev/null || true
	echo "---- log ----" >&2
	cat "$LOG" 2>/dev/null || true
	exit 1
}

[ -x "$DAEMON" ] || fail "missing bootsplashd"
[ -x "$CLIENT" ] || fail "missing client"
[ -x "$FAKE" ] || fail "missing fake-progress"

echo "smoke: workdir=$WORKDIR"

# Theme path that does not exist — must not kill vt backend.
"$DAEMON" -f "$FIFO" -b vt -o "$CONSOLE" -l "$LOG" -t /no/such/theme &
DPID=$!

i=0
while [ "$i" -lt 50 ]; do
	[ -p "$FIFO" ] && break
	i=$((i + 1))
	sleep 0.05
done
[ -p "$FIFO" ] || fail "FIFO not created"

"$FAKE" -f "$FIFO" -t 15 -s 0 -c "$CLIENT"

i=0
while [ "$i" -lt 50 ]; do
	if ! kill -0 "$DPID" 2>/dev/null; then
		break
	fi
	i=$((i + 1))
	sleep 0.1
done

if kill -0 "$DPID" 2>/dev/null; then
	fail "bootsplashd still running after QUIT"
fi
wait "$DPID" || true
DPID=""

[ -f "$CONSOLE" ] || fail "no console output"
# Full-screen paint overwrites the console file; only the final frame remains.
grep -q 'freebsd-bootsplash' "$CONSOLE" || fail "missing frame banner"
grep -q 'progress: 100%' "$CONSOLE" || fail "missing PROGRESS 100 on console"
grep -q 'status:   quit' "$CONSOLE" || fail "missing quit on console"

grep -q 'theme=.*/no/such/theme ignored' "$LOG" || fail "theme ignore not logged"
grep -q 'exit reason=QUIT' "$LOG" || fail "QUIT not logged"

# Backend drm falls back to vt
WORKDIR2=$(mktemp -d /tmp/bootsplashd-vt2.XXXXXX)
FIFO2="$WORKDIR2/f.fifo"
CONS2="$WORKDIR2/c.out"
LOG2="$WORKDIR2/a.log"
"$DAEMON" -f "$FIFO2" -b drm -o "$CONS2" -l "$LOG2" &
DPID=$!
i=0
while [ "$i" -lt 50 ]; do
	[ -p "$FIFO2" ] && break
	i=$((i + 1))
	sleep 0.05
done
"$CLIENT" -f "$FIFO2" MSG "drm-fallback"
"$CLIENT" -f "$FIFO2" QUIT
wait "$DPID" || true
DPID=""
grep -q 'not implemented; using vt' "$LOG2" || fail "drm fallback not logged"
# Final frame overwrites console file; accept banner + quit from last paint.
grep -q 'freebsd-bootsplash' "$CONS2" || fail "drm fallback frame missing"
grep -q 'status:   quit' "$CONS2" || fail "drm fallback quit missing"
rm -rf "$WORKDIR2"

# Install path still works with DESTDIR including rc.d
"$ROOT/tests/install-rollback-smoke.sh" >/dev/null

echo "PASS: bootsplashd-vt-smoke"
exit 0
