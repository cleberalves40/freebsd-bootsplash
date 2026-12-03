#!/bin/sh
# bootsplash-quit.sh — send QUIT and optionally wait for the agent pidfile (PR-6).
# Best-effort: never fails the caller.
#
# Usage:
#   bootsplash-quit.sh [-f fifo] [-c client] [-p pidfile] [-w wait_ms]

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
CLIENT="${BOOTSPLASH_CLIENT:-/usr/local/bin/bootsplash-client}"
PIDFILE="${BOOTSPLASH_PIDFILE:-/var/run/bootsplash.pid}"
WAIT_MS="${BOOTSPLASH_QUIT_WAIT_MS:-1500}"
EMIT=""

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

usage() {
	cat <<'EOF' >&2
usage: bootsplash-quit.sh [-f fifo] [-c client] [-p pidfile] [-w wait_ms]
env:   BOOTSPLASH_FIFO BOOTSPLASH_CLIENT BOOTSPLASH_PIDFILE BOOTSPLASH_QUIT_WAIT_MS
EOF
	exit 1
}

while [ $# -gt 0 ]; do
	case "$1" in
	-f|--fifo)
		[ $# -ge 2 ] || usage
		FIFO=$2
		shift 2
		;;
	-c|--client)
		[ $# -ge 2 ] || usage
		CLIENT=$2
		shift 2
		;;
	-p|--pidfile)
		[ $# -ge 2 ] || usage
		PIDFILE=$2
		shift 2
		;;
	-w|--wait-ms)
		[ $# -ge 2 ] || usage
		WAIT_MS=$2
		shift 2
		;;
	-h|--help)
		usage
		;;
	*)
		usage
		;;
	esac
done

case "$WAIT_MS" in
''|*[!0-9]*)
	WAIT_MS=1500
	;;
esac

if [ -x "$ROOT/tools/bootsplash-emit.sh" ]; then
	EMIT="$ROOT/tools/bootsplash-emit.sh"
elif [ -x /usr/local/libexec/freebsd-bootsplash/bootsplash-emit.sh ]; then
	EMIT=/usr/local/libexec/freebsd-bootsplash/bootsplash-emit.sh
fi

if [ -n "$EMIT" ]; then
	"$EMIT" -f "$FIFO" -c "$CLIENT" QUIT || true
elif [ -x "$CLIENT" ] && [ -p "$FIFO" ]; then
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
elif [ -p "$FIFO" ]; then
	(
		exec 3<>"$FIFO"
		printf 'QUIT\n' >&3
		exec 3<&- 3>&-
	) 2>/dev/null || true
fi

# Brief wait so LOGIN/getty Ly starts after SDL_Quit drops DRM master.
if [ "$WAIT_MS" -gt 0 ] && [ -f "$PIDFILE" ]; then
	elapsed=0
	step=50
	while [ "$elapsed" -lt "$WAIT_MS" ]; do
		if [ ! -f "$PIDFILE" ]; then
			break
		fi
		pid=$(cat "$PIDFILE" 2>/dev/null || true)
		if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
			break
		fi
		sleep 0.05
		elapsed=$((elapsed + step))
	done
fi

exit 0
