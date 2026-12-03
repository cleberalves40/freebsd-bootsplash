#!/bin/sh
# fake-progress.sh — emit simulated MSG/PROGRESS then QUIT on the FIFO.
# See docs/PROTOCOL.md
#
# Usage:
#   fake-progress.sh [-f fifo] [-t timeout_sec] [-c client_path]
#
# Hard timeout: if the script runs longer than timeout_sec, it still tries
# to send QUIT once and exits non-zero. Default timeout 20 (max 30 for Test #1).

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
TIMEOUT="${BOOTSPLASH_FAKE_PROGRESS_TIMEOUT:-20}"
CLIENT=""
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

usage() {
	cat <<'EOF' >&2
usage: fake-progress.sh [-f fifo] [-t timeout_sec] [-c client_path]
env:   BOOTSPLASH_FIFO  BOOTSPLASH_FAKE_PROGRESS_TIMEOUT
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
	echo "fake-progress: bad timeout: $TIMEOUT" >&2
	exit 1
	;;
esac
if [ "$TIMEOUT" -gt 30 ]; then
	echo "fake-progress: timeout capped at 30s (got $TIMEOUT)" >&2
	TIMEOUT=30
fi
if [ "$TIMEOUT" -lt 1 ]; then
	TIMEOUT=1
fi

if [ -z "$CLIENT" ]; then
	CLIENT="$ROOT/src/client/bootsplash-client"
fi
if [ ! -x "$CLIENT" ]; then
	echo "fake-progress: client not executable: $CLIENT" >&2
	exit 1
fi

if [ ! -p "$FIFO" ]; then
	echo "fake-progress: not a FIFO: $FIFO" >&2
	exit 1
fi

START=$(date +%s)
deadline=$((START + TIMEOUT))

still_ok() {
	now=$(date +%s)
	[ "$now" -lt "$deadline" ]
}

send() {
	if ! still_ok; then
		return 1
	fi
	"$CLIENT" -f "$FIFO" "$@"
}

# Watchdog: if we somehow hang on FIFO write, kill the process group path
# is owned by the caller; locally we just re-check deadline between sends.

set +e
send MSG "fake-progress start (timeout=${TIMEOUT}s)"
send PROGRESS 0
send MSG "mounting filesystems"
send PROGRESS 15
send MSG "starting networking"
send PROGRESS 40
send PING
send MSG "starting services"
send PROGRESS 70
send MSG "almost ready"
send PROGRESS 100
send MSG "fake-progress done"
send QUIT
rc=$?
set -e

if ! still_ok && [ "$rc" -ne 0 ]; then
	# Best-effort final QUIT if deadline hit mid-sequence
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
	echo "fake-progress: timed out after ${TIMEOUT}s" >&2
	exit 1
fi

# If QUIT failed for other reasons, surface it
if [ "$rc" -ne 0 ]; then
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
	exit "$rc"
fi
exit 0
