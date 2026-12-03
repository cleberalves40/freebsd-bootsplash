#!/bin/sh
# bootsplash-rc-watchdog.sh — safety QUIT if rc milestones never finish (PR-5).
# Runs in background via daemon(8); does not block boot.
#
# Usage:
#   bootsplash-rc-watchdog.sh [-f fifo] [-t timeout_sec] [-c client]

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
TIMEOUT="${BOOTSPLASH_RC_PROGRESS_TIMEOUT:-60}"
CLIENT="${BOOTSPLASH_CLIENT:-/usr/local/bin/bootsplash-client}"
EMIT=""

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

usage() {
	cat <<'EOF' >&2
usage: bootsplash-rc-watchdog.sh [-f fifo] [-t timeout_sec] [-c client]
env:   BOOTSPLASH_FIFO  BOOTSPLASH_RC_PROGRESS_TIMEOUT  BOOTSPLASH_CLIENT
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
	-t|--timeout)
		[ $# -ge 2 ] || usage
		TIMEOUT=$2
		shift 2
		;;
	-c|--client)
		[ $# -ge 2 ] || usage
		CLIENT=$2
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

case "$TIMEOUT" in
''|*[!0-9]*)
	TIMEOUT=60
	;;
esac
if [ "$TIMEOUT" -lt 5 ]; then
	TIMEOUT=5
fi
if [ "$TIMEOUT" -gt 180 ]; then
	TIMEOUT=180
fi

if [ -x "$ROOT/tools/bootsplash-emit.sh" ]; then
	EMIT="$ROOT/tools/bootsplash-emit.sh"
elif [ -x /usr/local/libexec/freebsd-bootsplash/bootsplash-emit.sh ]; then
	EMIT=/usr/local/libexec/freebsd-bootsplash/bootsplash-emit.sh
fi

sleep "$TIMEOUT"

# Best-effort: if the agent already quit, emit is a no-op.
if [ -n "$EMIT" ]; then
	"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "rc-progress watchdog timeout (${TIMEOUT}s)"
	"$EMIT" -f "$FIFO" -c "$CLIENT" QUIT
else
	[ -x "$CLIENT" ] || exit 0
	[ -p "$FIFO" ] || exit 0
	"$CLIENT" -f "$FIFO" MSG "rc-progress watchdog timeout (${TIMEOUT}s)" 2>/dev/null || true
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
fi
exit 0
