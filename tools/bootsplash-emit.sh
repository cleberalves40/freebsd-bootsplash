#!/bin/sh
# bootsplash-emit.sh — best-effort FIFO emit for rc milestones (PR-5).
# Never fails the caller: missing client/FIFO/agent → exit 0.
#
# Usage:
#   bootsplash-emit.sh [-f fifo] [-c client] PROGRESS <0-100>
#   bootsplash-emit.sh [-f fifo] [-c client] MSG <text...>
#   bootsplash-emit.sh [-f fifo] [-c client] QUIT|VERBOSE|PING

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
CLIENT="${BOOTSPLASH_CLIENT:-/usr/local/bin/bootsplash-client}"

usage() {
	cat <<'EOF' >&2
usage: bootsplash-emit.sh [-f fifo] [-c client] PROGRESS <0-100>
       bootsplash-emit.sh [-f fifo] [-c client] MSG <text...>
       bootsplash-emit.sh [-f fifo] [-c client] QUIT|VERBOSE|PING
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
	-h|--help)
		usage
		;;
	--)
		shift
		break
		;;
	-*)
		usage
		;;
	*)
		break
		;;
	esac
done

[ $# -ge 1 ] || usage

if [ ! -x "$CLIENT" ]; then
	exit 0
fi
if [ ! -p "$FIFO" ]; then
	exit 0
fi

# Retry briefly: DRM agent opens the FIFO only after SDL/KMS is up. Each client
# attempt has its own write timeout so we never freeze rc (Test #6).
RETRIES=${BOOTSPLASH_EMIT_RETRIES:-5}
RETRY_SLEEP=${BOOTSPLASH_EMIT_RETRY_SLEEP:-0.4}
# Keep each attempt short when retrying.
BOOTSPLASH_CLIENT_TIMEOUT_MS=${BOOTSPLASH_CLIENT_TIMEOUT_MS:-400}
export BOOTSPLASH_CLIENT_TIMEOUT_MS

set +e
n=0
while [ "$n" -lt "$RETRIES" ]; do
	if "$CLIENT" -f "$FIFO" "$@" >/dev/null 2>&1; then
		exit 0
	fi
	n=$((n + 1))
	[ "$n" -lt "$RETRIES" ] || break
	sleep "$RETRY_SLEEP" 2>/dev/null || sleep 1
done
exit 0
