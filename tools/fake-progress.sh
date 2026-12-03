#!/bin/sh
# fake-progress.sh — emit simulated MSG/PROGRESS then QUIT on the FIFO.
# See docs/PROTOCOL.md
#
# Usage:
#   fake-progress.sh [-f fifo] [-t timeout_sec] [-s step_delay_sec] [-c client_path]
#
# Hard timeout: if the script runs longer than timeout_sec, it still tries
# to send QUIT once and exits non-zero. Default timeout 20 (max 30 for Test #1).
# step_delay (default 2) spaces messages so they are visible on vt during boot.

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
TIMEOUT="${BOOTSPLASH_FAKE_PROGRESS_TIMEOUT:-20}"
STEP="${BOOTSPLASH_FAKE_PROGRESS_STEP:-2}"
CLIENT=""
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

usage() {
	cat <<'EOF' >&2
usage: fake-progress.sh [-f fifo] [-t timeout_sec] [-s step_delay_sec] [-c client_path]
env:   BOOTSPLASH_FIFO  BOOTSPLASH_FAKE_PROGRESS_TIMEOUT  BOOTSPLASH_FAKE_PROGRESS_STEP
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
	-s|--step)
		[ $# -ge 2 ] || usage
		STEP=$2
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

case "$STEP" in
''|*[!0-9]*)
	echo "fake-progress: bad step delay: $STEP" >&2
	exit 1
	;;
esac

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

pace() {
	[ "$STEP" -gt 0 ] || return 0
	still_ok || return 1
	sleep "$STEP"
}

set +e
send MSG "fake-progress start (timeout=${TIMEOUT}s step=${STEP}s)"
pace
send PROGRESS 0
pace
send MSG "mounting filesystems"
pace
send PROGRESS 15
pace
send MSG "starting networking"
pace
send PROGRESS 40
pace
send PING
pace
send MSG "starting services"
pace
send PROGRESS 70
pace
send MSG "almost ready"
pace
send PROGRESS 100
pace
send MSG "fake-progress done"
send QUIT
rc=$?
set -e

if ! still_ok && [ "$rc" -ne 0 ]; then
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
	echo "fake-progress: timed out after ${TIMEOUT}s" >&2
	exit 1
fi

if [ "$rc" -ne 0 ]; then
	"$CLIENT" -f "$FIFO" QUIT 2>/dev/null || true
	exit "$rc"
fi
exit 0
