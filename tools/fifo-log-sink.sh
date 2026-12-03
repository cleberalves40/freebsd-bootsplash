#!/bin/sh
# fifo-log-sink.sh — log-only FIFO listener (stand-in for bootsplashd until PR-3).
# See docs/PROTOCOL.md
#
# Usage:
#   fifo-log-sink.sh [-f fifo] [-o logfile] [--no-create]
#
# Opens the FIFO read-write so writers are not stuck waiting for a reader.
# Exits cleanly on QUIT or VERBOSE.

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
LOG="${BOOTSPLASH_LOG:-}"
CREATE=1

usage() {
	cat <<'EOF' >&2
usage: fifo-log-sink.sh [-f fifo] [-o logfile] [--no-create]
env:   BOOTSPLASH_FIFO  BOOTSPLASH_LOG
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
	-o|--log)
		[ $# -ge 2 ] || usage
		LOG=$2
		shift 2
		;;
	--no-create)
		CREATE=0
		shift
		;;
	-h|--help)
		usage
		;;
	*)
		usage
		;;
	esac
done

if [ -z "$LOG" ]; then
	LOG=$(dirname "$FIFO")/bootsplash-sink.log
fi

dir=$(dirname "$FIFO")
mkdir -p "$dir"
mkdir -p "$(dirname "$LOG")"

if [ ! -p "$FIFO" ]; then
	if [ "$CREATE" -eq 1 ]; then
		rm -f "$FIFO"
		mkfifo -m 0600 "$FIFO"
	else
		echo "fifo-log-sink: missing FIFO: $FIFO" >&2
		exit 1
	fi
fi

logline() {
	ts=$(date '+%Y-%m-%dT%H:%M:%S')
	printf '%s %s\n' "$ts" "$*" >>"$LOG"
}

logline "SINK start fifo=$FIFO"

# RDWR open: reader side ready for writers immediately.
exec 3<>"$FIFO"

cleanup() {
	exec 3<&- 3>&- 2>/dev/null || true
}
trap cleanup EXIT INT TERM

while IFS= read -r line <&3; do
	line=$(printf '%s' "$line" | tr -d '\r')
	[ -n "$line" ] || continue

	logline "RX $line"

	case "$line" in
	QUIT|VERBOSE)
		logline "SINK exit reason=$line"
		exit 0
		;;
	PROGRESS\ *|MSG\ *|PING)
		;;
	*)
		logline "WARN unknown: $line"
		;;
	esac
done

logline "SINK EOF"
exit 0
