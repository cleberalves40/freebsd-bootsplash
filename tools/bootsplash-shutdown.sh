#!/bin/sh
# bootsplash-shutdown.sh — best-effort userspace splash during rc.shutdown (spike L1).
# Default path is vt (safe while the graphical stack is tearing down).
# Never blocks shutdown for long: launches daemon + timed QUIT in the background.
#
# Usage:
#   bootsplash-shutdown.sh [-f fifo] [-b vt|drm|auto] [-l log] [-o console]
#                          [-c client] [-d daemon] [-w hold_sec] [-m message]

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash-shutdown.fifo}"
BACKEND="${BOOTSPLASH_SHUTDOWN_BACKEND:-vt}"
LOG="${BOOTSPLASH_LOG:-/var/log/bootsplash.log}"
CONSOLE="${BOOTSPLASH_CONSOLE:-/dev/ttyv0}"
CLIENT="${BOOTSPLASH_CLIENT:-/usr/local/bin/bootsplash-client}"
DAEMON="${BOOTSPLASH_DAEMON:-/usr/local/libexec/freebsd-bootsplash/bootsplashd}"
HOLD_SEC="${BOOTSPLASH_SHUTDOWN_HOLD_SEC:-6}"
MSG="${BOOTSPLASH_SHUTDOWN_MSG:-Shutting down...}"
PIDFILE="${BOOTSPLASH_SHUTDOWN_PIDFILE:-/var/run/bootsplash-shutdown.pid}"

usage() {
	cat <<'EOF' >&2
usage: bootsplash-shutdown.sh [-f fifo] [-b vt|drm|auto] [-l log] [-o console]
       [-c client] [-d daemon] [-w hold_sec] [-m message]
EOF
	exit 1
}

while [ $# -gt 0 ]; do
	case "$1" in
	-f) [ $# -ge 2 ] || usage; FIFO=$2; shift 2 ;;
	-b) [ $# -ge 2 ] || usage; BACKEND=$2; shift 2 ;;
	-l) [ $# -ge 2 ] || usage; LOG=$2; shift 2 ;;
	-o) [ $# -ge 2 ] || usage; CONSOLE=$2; shift 2 ;;
	-c) [ $# -ge 2 ] || usage; CLIENT=$2; shift 2 ;;
	-d) [ $# -ge 2 ] || usage; DAEMON=$2; shift 2 ;;
	-w) [ $# -ge 2 ] || usage; HOLD_SEC=$2; shift 2 ;;
	-m) [ $# -ge 2 ] || usage; MSG=$2; shift 2 ;;
	-h|--help) usage ;;
	*) usage ;;
	esac
done

ts() {
	date '+%Y-%m-%dT%H:%M:%S' 2>/dev/null || echo unknown
}

log() {
	printf '%s INFO shutdown %s\n' "$(ts)" "$*" >>"$LOG" 2>/dev/null || true
}

# Never fail the caller.
if [ ! -x "$DAEMON" ] || [ ! -x "$CLIENT" ]; then
	log "skip missing daemon/client"
	exit 0
fi

fifo_dir=$(dirname "$FIFO")
mkdir -p "$fifo_dir" 2>/dev/null || true
if [ ! -p "$FIFO" ]; then
	rm -f "$FIFO" 2>/dev/null || true
	mkfifo -m 0600 "$FIFO" 2>/dev/null || {
		log "skip mkfifo $FIFO"
		exit 0
	}
fi

# Prefer vt for the spike. drm/auto may fail if KMS is still held.
case "$BACKEND" in
vt|drm|auto) ;;
*) BACKEND=vt ;;
esac

if [ -f "$PIDFILE" ]; then
	pkill -F "$PIDFILE" 2>/dev/null || true
	rm -f "$PIDFILE"
fi

log "start backend=$BACKEND hold=${HOLD_SEC}s msg=$MSG"

mkdir -p "$(dirname "$PIDFILE")" 2>/dev/null || true
rm -f "$PIDFILE"

launched=0
if /usr/sbin/daemon -p "$PIDFILE" -T bootsplash-shutdown \
	"$DAEMON" -f "$FIFO" -b "$BACKEND" -o "$CONSOLE" -l "$LOG" 2>/dev/null; then
	launched=1
else
	# Fallback when daemon(8) -p cannot write the pidfile (e.g. odd /tmp views).
	"$DAEMON" -f "$FIFO" -b "$BACKEND" -o "$CONSOLE" -l "$LOG" >/dev/null 2>&1 &
	echo $! >"$PIDFILE" 2>/dev/null || true
	launched=1
	log "daemon -p failed; using background fallback pid=$(cat "$PIDFILE" 2>/dev/null || echo ?)"
fi

if [ "$launched" -ne 1 ]; then
	log "daemon launch failed"
	exit 0
fi

# Brief wait for vt agent to open the FIFO (client has its own timeout).
i=0
while [ "$i" -lt 30 ]; do
	if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
		break
	fi
	i=$((i + 1))
	sleep 0.05
done

BOOTSPLASH_CLIENT_TIMEOUT_MS=800
export BOOTSPLASH_CLIENT_TIMEOUT_MS
"$CLIENT" -f "$FIFO" MSG "$MSG" >/dev/null 2>&1 || true
"$CLIENT" -f "$FIFO" PROGRESS 100 >/dev/null 2>&1 || true

# Background hold + QUIT so rc.shutdown is not blocked.
(
	sleep "$HOLD_SEC" 2>/dev/null || sleep 5
	"$CLIENT" -f "$FIFO" QUIT >/dev/null 2>&1 || true
	if [ -f "$PIDFILE" ]; then
		pkill -F "$PIDFILE" 2>/dev/null || true
		rm -f "$PIDFILE"
	fi
	log "hold done"
) >/dev/null 2>&1 &

exit 0
